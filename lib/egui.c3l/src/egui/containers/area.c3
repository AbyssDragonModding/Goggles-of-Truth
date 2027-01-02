<*
 Area: a floating, optionally movable region on its own paint layer (egui/src/containers/area.rs).
 Windows, popups, menus and tooltips are all Areas.

   area::new(id::new("my_area")).default_pos({ 100, 100 }).movable(true)
       .show(ctx, fn (Ui* ui, void* app) { ui.label("Floating!"); }, app);
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<*
 An area on the screen that can be moved by dragging. Rust: `egui::Area`.

 It is a `Ui` that has no parent: it floats on its own layer, above the background. It has no frame or
 own size. It is potentially movable. It is the foundation for windows and popups.

 This forms the base of the `Window` container.
*>
struct Area
{
	Id id;  // identifies the area and its layer
	UiStackInfo info_;  // given to the contents' UiStack (default: kind GENERIC_AREA)
	bool has_sense;  // is `sense_` set
	Sense sense_;  // what the area itself senses (default: drag if movable, click if interactable)
	Order order_;  // paint order
	bool movable_;  // can be dragged
	bool interactable_;  // receives input
	bool enabled_;  // are the contents enabled
	bool constrain_;  // kept within `constrain_rect_`
	bool has_constrain_rect;  // is `constrain_rect_` set (default: the content rect)
	Rect constrain_rect_;
	bool has_fixed_pos;  // is `fixed_pos_` set
	Pos2 fixed_pos_;
	bool has_default_pos;  // is `default_pos_` set
	Pos2 default_pos_;
	Align2 pivot_;  // which point of the area the position refers to
	bool has_anchor;  // is the area anchored to the screen
	Align2 anchor_align;
	Vec2 anchor_offset;  // offset from the anchor
	bool has_default_size;  // is `default_size_` set
	Vec2 default_size_;  // NaN on an axis: the style's `default_area_size`
	bool fade_in_;  // fade in when it becomes visible
	Layout layout_;  // layout of the contents
	bool sizing_pass_;  // force a sizing pass (contents measured invisibly)
	bool sizing_pass_hidden;   // hide the first frame (kept for older callers; see `sizing_pass`)
	Id accessibility_parent_;  // the widget the area belongs to in the accessibility tree (ID_NULL: none)
	String accessible_name_;  // name for screen readers (the name of the area Ui's AccessKit node)
	bool has_role;  // is `role_` set
	Role role_;  // the role of the area Ui's AccessKit node (default: from its `UiKind`)
	bool has_widget_info;  // is `widget_info_` set
	WidgetInfo widget_info_;  // the widget info of the move widget (see `Area.with_widget_info`)
}

<* Change the `UiKind` of the area (for `Ui.stack`). Default: `GENERIC_AREA`. Rust: `Area::kind`. *>
fn Area Area.kind(self, UiKind kind) { self.info_ = ui_stack_info::new(kind); return self; }
<* Set the `UiStackInfo` of the area's `Ui`. Default: kind `GENERIC_AREA`. Rust: `Area::info`. *>
fn Area Area.info(self, UiStackInfo info) { self.info_ = info; return self; }
<*
 Nest the area under this widget in the accessibility tree. Rust: `Area::accessibility_parent`.

 Popups, menus and tooltips use this to hang under the widget that opened them,
 instead of floating at the root of the tree.
*>
fn Area Area.accessibility_parent(self, Id widget_id) { self.accessibility_parent_ = widget_id; return self; }
<*
 Name the area in the accessibility tree. The role comes from the `UiKind`; the name is what a screen
 reader or a test finds it by (it names the area Ui's node, see `UiBuilder.accessibility_label`). Rust: `Area::accessible_name`.
*>
fn Area Area.accessible_name(self, String name) { self.accessible_name_ = name; return self; }
<*
 Give the area a role in the accessibility tree other than the one its `UiKind` implies,
 e.g. `Role.ALERT` for a toast. Rust: `Area::role`.
*>
fn Area Area.role(self, Role role) { self.has_role = true; self.role_ = role; return self; }
<*
 Describe the area's move widget (the accessibility parent of the area's Ui) with `info`, e.g. a Window. It is
 applied before the area's Ui is created, so that the Ui hangs under it. Rust: `Prepared::with_widget_info`.
*>
fn Area Area.with_widget_info(self, WidgetInfo info) { self.has_widget_info = true; self.widget_info_ = info; return self; }
<*
 If false, no content responds to click and widgets will be shown grayed out.
 You won't be able to move the window. Default: `true`. Rust: `Area::enabled`.
*>
fn Area Area.enabled(self, bool enabled) { self.enabled_ = enabled; return self; }
<* Are the contents enabled? Rust: `Area::is_enabled`. *>
fn bool Area.is_enabled(&self) => self.enabled_;
<* Can the user drag it (movable and enabled)? Rust: `Area::is_movable`. *>
fn bool Area.is_movable(&self) => self.movable_ && self.enabled_;
<*
 Explicitly set a sense. Rust: `Area::sense`.

 If not set, this will default to `SENSE_DRAG` if movable and `SENSE_HOVER` otherwise (Rust also
 senses clicks for interactable areas).
*>
fn Area Area.sense(self, Sense sense) { self.has_sense = true; self.sense_ = sense; return self; }
<* Which paint order the area is in, e.g. `order(FOREGROUND)` for an area that should always be on top. Rust: `Area::order`. *>
fn Area Area.order(self, Order o) { self.order_ = o; return self; }
<* Moveable by dragging the area? Movable areas are interactable. Rust: `Area::movable`. *>
fn Area Area.movable(self, bool m) { self.movable_ = m; self.interactable_ |= m; return self; }
<*
 If false, clicks goes straight through to what is behind us. Can be used for semi-invisible areas that
 the user should be able to click through. Non-interactable areas can't be moved. Default: `true`.
 Rust: `Area::interactable`.
*>
fn Area Area.interactable(self, bool i) { self.interactable_ = i; self.movable_ &= i; return self; }
<* Constrains this area to `Context.content_rect` (or to `constrain_to`)? Default: `true`. Rust: `Area::constrain`. *>
fn Area Area.constrain(self, bool c) { self.constrain_ = c; return self; }
<*
 Constrain the movement of the window to the given rectangle (also its clip rect).
 For instance: `.constrain_to(ctx.content_rect())`. Rust: `Area::constrain_to`.
*>
fn Area Area.constrain_to(self, Rect constrain_rect)
{
	self.constrain_ = true;
	self.has_constrain_rect = true;
	self.constrain_rect_ = constrain_rect;
	return self;
}
<* Positions the window and prevents it from being moved. Rust: `Area::fixed_pos`. *>
fn Area Area.fixed_pos(self, Pos2 p) { self.has_fixed_pos = true; self.fixed_pos_ = p; self.movable_ = false; return self; }
<* Positions the window but you can still move it. Rust: `Area::current_pos`. *>
fn Area Area.current_pos(self, Pos2 p) { self.has_fixed_pos = true; self.fixed_pos_ = p; return self; }
<* Position the first time the area is shown. Rust: `Area::default_pos`. *>
fn Area Area.default_pos(self, Pos2 p) { self.has_default_pos = true; self.default_pos_ = p; return self; }
<*
 Where the "root" of the area is. Rust: `Area::pivot`.

 For instance, if you set this to `emath::RIGHT_TOP` then `Area.fixed_pos` will set the position of the
 right-top corner of the area. Default: `LEFT_TOP`.
*>
fn Area Area.pivot(self, Align2 p) { self.pivot_ = p; return self; }
<*
 Set anchor and distance. Rust: `Area::anchor`.

 An anchor of `emath::RIGHT_TOP` means "put the right-top corner of the window in the right-top corner
 of the screen". The offset is added to the position, so e.g. an offset of `{ -5.0, 5.0 }` would move
 the window left and down from the given anchor.

 Anchoring also makes the window immovable.

 It is an error to set both an anchor and a position.
*>
fn Area Area.anchor(self, Align2 align, Vec2 offset)
{
	self.has_anchor = true;
	self.anchor_align = align;
	self.anchor_offset = offset;
	return self.movable(false);
}
<*
 The size used for the `Ui.max_rect` the first frame. Rust: `Area::default_size`.

 Text will wrap at this width, and images that expand to fill the available space
 will expand to this size.

 If the contents are smaller than this size, the area will shrink to fit the contents.
 If the contents overflow, the area will grow.

 If not set, `Spacing.default_area_size` will be used.
*>
fn Area Area.default_size(self, Vec2 s) { self.has_default_size = true; self.default_size_ = s; return self; }
<* The width the contents may use (wrap width); see `Area.default_size`. Rust: `Area::default_width`. *>
fn Area Area.default_width(self, float w)
{
	if (!self.has_default_size) self.default_size_ = { w, float::nan };
	self.has_default_size = true;
	self.default_size_.x = w;
	return self;
}
<* The height the contents may use; see `Area.default_size`. Rust: `Area::default_height`. *>
fn Area Area.default_height(self, float h)
{
	if (!self.has_default_size) self.default_size_ = { float::nan, h };
	self.has_default_size = true;
	self.default_size_.y = h;
	return self;
}
<* If `true`, quickly fade in the area. Default: `true`. Rust: `Area::fade_in`. *>
fn Area Area.fade_in(self, bool fade_in) { self.fade_in_ = fade_in; return self; }
<* Set the layout for the child Ui (default: top-down). Rust: `Area::layout`. *>
fn Area Area.layout(self, Layout layout) { self.layout_ = layout; return self; }
<*
 While true, a sizing pass will be done: the area will be invisible and the contents will be laid out to
 estimate the proper containing size of the area. If false, there will be no change to the default area
 behavior. This is useful if the area contents are dynamic and you need to make sure the area adjusts
 its size accordingly. A sizing pass is also done the first time an area is shown.

 This should only be set to true during the specific frames you want to force a sizing pass.
 Do NOT hard-code this as `.sizing_pass(true)`, as it will cause the area to never be visible.

 Default: `false`. Rust: `Area::sizing_pass`.
 @param resize : "if true, the area will be resized to fit its contents; false keeps the default area resizing behavior"
*>
fn Area Area.sizing_pass(self, bool resize) { self.sizing_pass_ = resize; return self; }

<* The layer the area paints on. Rust: `Area::layer`. *>
fn LayerId Area.layer(&self) => { self.order_, self.id };

<*
 A child Ui at `max_rect` with the ids of `Ui.new_child_at` and the UiStackInfo `info` (the kind of container,
 its frame and tags), so that `Ui.stack` / `Ui.contained_in` see it.
*>
fn Ui child_ui_with_info(Ui* parent, Rect max_rect, Layout layout, String id_salt, UiStackInfo info) @private
{
	Id child_id = parent.id.with_int(parent.next_auto_id_salt).with(id_salt);
	Ui child = parent.new_child(ui_builder::new().max_rect(max_rect).layout(layout).scope_id(child_id).ui_stack_info(info));
	child.next_auto_id_salt = (ulong)child_id.with("auto");
	return child;
}

<* The id of the move/interaction widget of an area. *>
fn Id area_move_id(Id id) @private => id.with("__area_move");

<*
 Show the area with its contents. Returns a Response covering the area (dragged() while it is moved;
 `should_close()` if the contents called `ui.close()`). Rust: `Area::show`.
*>
fn InnerResponse Area.show(&self, Context* ctx, UiFn add_contents, void* user = null)
{
	LayerId layer = self.layer();
	Rect constrain_rect = self.has_constrain_rect ? self.constrain_rect_ : ctx.content_rect();
	AreaState* existing = ctx.memory().areas.get(self.id);
	bool is_new = existing == null;
	bool sizing_pass = is_new || self.sizing_pass_;
	AreaState st;
	if (existing)
	{
		st = *existing;
	}
	else
	{
		Pos2 start = self.has_default_pos ? self.default_pos_ : ctx.screen_rect().min + (Vec2){ 32, 32 };
		st = { .pivot_pos = start };
	}
	if (self.sizing_pass_) st.has_size = false;
	st.interactable = self.interactable_ && !sizing_pass;
	Vec2 size = st.has_size ? st.size : vec2::ZERO;

	// When did it become visible (for `fade_in`)?
	Id visible_at_id = self.id.with("__area_visible_at");
	double* visible_at = ctx.memory().data.get_or_default(visible_at_id, double);
	if (!ctx.memory().areas.visible_last_frame(layer) || *visible_at == 0) *visible_at = ctx.input().time;

	// Position: fixed, anchored or remembered (pivot_pos is the left-top corner).
	if (self.has_fixed_pos)
	{
		st.pivot_pos = self.fixed_pos_ - self.pivot_.anchor_size_factor() * size;
	}
	else if (self.has_anchor)
	{
		st.pivot_pos = self.anchor_align.align_size_within_rect(size, constrain_rect).min + self.anchor_offset;
	}
	else if (is_new)
	{
		st.pivot_pos -= self.pivot_.anchor_size_factor() * size;
	}

	// Move by dragging (uses last frame's rectangle).
	Rect last_rect = rect::from_min_size(st.pivot_pos, size);
	Response move = {};
	bool has_move = false;
	// Must come before the widget is created, since that is when its node is placed.
	if (!self.accessibility_parent_.is_null()) ctx.register_accesskit_parent(area_move_id(self.id), self.accessibility_parent_);
	if (self.interactable_ && st.has_size)
	{
		// Rust: `Sense::DRAG` if movable, else `Sense::CLICK` (clicks bring the area to the front).
		Sense sense = self.has_sense ? self.sense_ : self.movable_ ? SENSE_DRAG : (Sense){ .click = true };
		move = ctx.interact(ctx.screen_rect(), layer, area_move_id(self.id), last_rect.intersect(constrain_rect), sense, self.enabled_, !sizing_pass);
		has_move = true;
		if (self.is_movable() && move.dragged())
		{
			st.pivot_pos += ctx.input().pointer.delta;
			ctx.set_cursor_icon(GRABBING);
		}
		if (move.dragged() || move.clicked() || !ctx.memory().areas.visible_last_frame(layer))
		{
			ctx.memory().areas.move_to_top(layer);
		}
	}

	if (self.has_widget_info)
	{
		if (!has_move)
		{
			// Rust always creates the move widget; here it only exists when the area is interactable.
			move = { .ctx = ctx, .layer_id = layer, .id = area_move_id(self.id), .rect = last_rect, .enabled = self.enabled_ };
		}
		move.widget_info_of(self.widget_info_);
	}

	if (self.constrain_ && st.has_size)
	{
		st.pivot_pos = math::max(math::min(st.pivot_pos, constrain_rect.max - size), constrain_rect.min);
	}
	st.pivot_pos = math::round(st.pivot_pos);

	Vec2 max_size = ctx.style.spacing.default_area_size;
	if (self.has_default_size)
	{
		if (!math::is_nan(self.default_size_.x)) max_size.x = self.default_size_.x;
		if (!math::is_nan(self.default_size_.y)) max_size.y = self.default_size_.y;
	}
	if (st.has_size && !sizing_pass) max_size = st.size;   // Rust: the size measured last frame
	Rect max_rect = rect::from_min_size(st.pivot_pos, max_size);
	UiBuilder builder = ui_builder::new()
		.ui_stack_info(self.info_)
		.layer_id(layer)
		.max_rect(max_rect)
		.layout(self.layout_)
		.accessibility_parent(area_move_id(self.id))
		.closable();
	if (!self.enabled_) builder = builder.disabled();
	if (sizing_pass) builder = builder.sizing_pass().invisible();
	if (self.accessible_name_.len) builder = builder.accessibility_label(self.accessible_name_);
	if (self.has_role) builder = builder.accessibility_role(self.role_);
	Ui ui = ui::from_builder(ctx, self.id, builder);
	ui.set_clip_rect(constrain_rect.intersect(ctx.screen_rect()));
	if (self.fade_in_)
	{
		float age = (float)(ctx.input().time - *visible_at) + ctx.input().predicted_dt * 0.5f;
		float opacity = emath::remap_clamp(age, { 0.0f, ctx.style.animation_time }, { 0.0f, 1.0f });
		opacity = easing::quadratic_out(opacity);  // slow fade-out = quick fade-in
		ui.multiply_opacity(opacity);
		if (opacity < 1.0f) ctx.request_repaint();
	}
	add_contents(&ui, user);

	Rect content = ui.min_rect();
	st.size = content.size();
	st.has_size = true;
	st.pivot_pos = content.min;
	st.visible_this_frame = true;
	st.last_frame_nr = ctx.frame_nr;
	ctx.memory().areas.set_state(layer, st);
	if (sizing_pass) ctx.request_repaint();   // a second frame positions it with its real size

	PointerState* p = &ctx.input().pointer;
	Response r = { .ctx = ctx, .layer_id = layer, .id = self.id, .rect = content, .interact_rect = content,
	               .sense = SENSE_HOVER, .enabled = self.enabled_ };
	if (try pos = p.latest_pos()) r.contains_pointer_ = content.contains(pos) && ctx.hits.layer.eq(layer);
	if (has_move)
	{
		r.hovered_ = move.hovered_;
		r.clicked_ = move.clicked_;
		r.dragged_ = move.dragged_;
		r.drag_started_ = move.drag_started_;
		r.drag_stopped_ = move.drag_stopped_;
		r.is_pointer_button_down_on_ = move.is_pointer_button_down_on_;
	}
	if (ui.should_close()) r.set_close();
	return { user, r };
}

<* Fraction of the size to subtract from a position to get the left-top corner. *>
fn Vec2 Align2.anchor_size_factor(self) => { self.x.factor, self.y.factor };

<* The left-top corner of the area. Rust: `AreaState::left_top_pos`. *>
fn Pos2 AreaState.left_top_pos(&self) => math::round(self.pivot_pos);
<* Move the area so its left-top corner is at `pos`. Rust: `AreaState::set_left_top_pos`. *>
fn void AreaState.set_left_top_pos(&self, Pos2 pos) => self.pivot_pos = pos;

<* Associated functions of `AreaState`. *>
module egui::area_state;
import egui;

<*
 The state of the area `id`, if it has been shown. Rust: `AreaState::load`.
 @return? NOT_FOUND
*>
fn AreaState? load(Context* ctx, Id id)
{
	AreaState* st = ctx.memory().areas.get(id);
	if (!st) return NOT_FOUND~;
	return *st;
}

module egui::area;
import emath;
import egui;

<* A movable area in the middle order, constrained to the screen. The `id` must be globally unique. Rust: `Area::new(id)`. *>
fn Area new(Id id)
	=> { .id = id, .info_ = ui_stack_info::new(GENERIC_AREA), .order_ = MIDDLE, .movable_ = true, .interactable_ = true,
	     .enabled_ = true, .constrain_ = true, .pivot_ = emath::LEFT_TOP, .fade_in_ = true, .layout_ = layout::default_() };
