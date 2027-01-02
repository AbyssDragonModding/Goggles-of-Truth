<*
 Dragging tabs and choosing where they land (egui_dock/src/widgets/dock_area/drag_and_drop.rs).

 These types are `pub(super)` in Rust (internal to `DockArea`); they are public here so the generic `DockArea`
 code can use them. `Option` fields are `has_x` + `x`; `Option<TabDestination>` returns are `TabDestination?`
 failing with `NOT_FOUND`.
*>
module egui_dock;
import egui, emath, ecolor, epaint, std::math @norecurse;

<* Describes the element the pointer is over while a tab is dragged. *>
struct HoverData
{
	<* Rect of the hovered element. *>
	Rect rect;
	<* The "address" of the tab/node being hovered over. *>
	TreeComponent dst;
	<* If a tab title or the tab head is hovered, this is the rect of it. *>
	bool has_tab;
	Rect tab;
	<*
	 C3 extension (not in egui_dock): the hovered node is the central node (see `Tree.enable_central_node`), which
	 takes no tabs: no centre (append) drop target is offered over it, only splits and new windows.
	*>
	bool central;
}

<* Specifies the location of a tab on the tree, used when moving tabs. *>
struct DragData
{
	<*
	 The dragged tab (`TAB`). C3 extension: a `NODE` is the leaf of a floating window moved with
	 `DockArea.window_drag_docks`; it docks with all its tabs and offers no new-window destination.
	*>
	TreeComponent src;
	Rect rect;
}

<* Which variant a `TreeComponent` is. *>
enum TreeComponentKind
{
	SURFACE,
	NODE,
	TAB,
}

<* A surface, node or tab of a `DockState` (Rust: `enum TreeComponent`; build it with `tree_component::...`). *>
struct TreeComponent
{
	TreeComponentKind kind;
	<* `SURFACE`: the surface. *>
	SurfaceIndex surface;
	<* `NODE`: the node. *>
	NodePath node;
	<* `TAB`: the tab. *>
	TabPath tab;
}

<* A surface and maybe a node in it (Rust: the tuple `(SurfaceIndex, Option<NodeIndex>)`). *>
struct NodeAddress
{
	SurfaceIndex surface;
	bool has_node;
	NodeIndex node;
}

<* Where a tab dropped onto this component goes. *>
fn TabDestination TreeComponent.as_tab_destination(&self)
{
	switch (self.kind)
	{
		case SURFACE: return tab_destination::empty_surface(self.surface);
		case NODE: return tab_destination::node(self.node, tab_insert::append());
		case TAB: return tab_destination::node(self.tab.node_path(), tab_insert::insert(self.tab.tab));
	}
}

<* The surface and, unless this is a surface, the node of this component. *>
fn NodeAddress TreeComponent.node_address(&self)
{
	switch (self.kind)
	{
		case SURFACE: return { self.surface, false, 0 };
		case NODE: return { self.node.surface, true, self.node.node };
		case TAB: return { self.tab.surface, true, self.tab.node };
	}
}

<* The surface of this component. *>
fn SurfaceIndex TreeComponent.surface_address(&self)
{
	switch (self.kind)
	{
		case SURFACE: return self.surface;
		case NODE: return self.node.surface;
		case TAB: return self.tab.surface;
	}
}

<* Is this a `SURFACE`? *>
fn bool TreeComponent.is_surface(&self) => self.kind == SURFACE;

fn Painter make_overlay_painter(Ui* ui) @private
{
	Id id = egui::id::unique("overlay");
	LayerId layer_id = layer_id::new(FOREGROUND, id);
	return ui.ctx.layer_painter(layer_id);
}

fn void draw_highlight_rect(Rect rect, Ui* ui, egui_dock::Style* style) @private
{
	Painter painter = make_overlay_painter(ui);
	LeafHighlighting* h = &style.overlay.hovered_leaf_highlight;
	painter.rect(rect.expand(h.expansion), h.corner_radius, h.color, h.stroke, INSIDE);
}

<*
 Draws one of the Tab drop destination icons inside `rect`, which one you get is specified by `split`
 (Rust: `split: Option<Split>`, here `has_split` + `split`).
*>
fn bool button_ui(Rect rect, Ui* ui, bool* lock, Pos2 mouse_pos, egui_dock::Style* style, bool has_split, Split split) @private
{
	OverlayStyle* visuals = &style.overlay;
	Stroke button_stroke = stroke::new(1.0f, visuals.button_color);
	Painter painter = make_overlay_painter(ui);
	painter.rect_stroke(rect, corner_radius::ZERO, visuals.button_border_stroke, INSIDE);
	rect = rect.shrink(rect.width() * 0.1f);
	painter.rect_stroke(rect, corner_radius::ZERO, button_stroke, INSIDE);
	Rect rim = rect::from_two_pos(rect.min, rect.lerp_inside({ 1.0f, 0.1f }));
	painter.rect(rim, corner_radius::ZERO, visuals.button_color, stroke::NONE, INSIDE);

	if (has_split)
	{
		for (usz i = 0; i < DASHED_LINE_ALPHAS.len; i += 2)
		{
			Pos2 start = rect.lerp_inside(lerp_vec(split, DASHED_LINE_ALPHAS[i]));
			Pos2 end = rect.lerp_inside(lerp_vec(split, DASHED_LINE_ALPHAS[i + 1]));
			painter.line_segment(start, end, button_stroke);
		}
	}
	bool is_mouse_over = rect.expand(style.overlay.feel.interact_expansion).contains(mouse_pos);
	if (is_mouse_over && !*lock)
	{
		Vec2 vertical_alphas = { 1.0f, 0.5f };
		Vec2 horizontal_alphas = { 0.5f, 1.0f };
		Rect r = rect;
		if (has_split)
		{
			switch (split)
			{
				case ABOVE: r = rect::from_min_size(rect.min, rect.size() * vertical_alphas);
				case LEFT: r = rect::from_min_size(rect.min, rect.size() * horizontal_alphas);
				case BELOW: r = rect::from_min_size(rect.lerp_inside(lerp_vec(BELOW, 0.0f)), rect.size() * vertical_alphas);
				case RIGHT: r = rect::from_min_size(rect.lerp_inside(lerp_vec(RIGHT, 0.0f)), rect.size() * horizontal_alphas);
			}
		}
		painter.rect_filled(r, corner_radius::ZERO, style.overlay.selection_color);
	}
	*lock |= is_mouse_over;
	return is_mouse_over;
}

const float[8] DASHED_LINE_ALPHAS @private = { 0.0625f, 0.1875f, 0.3125f, 0.4375f, 0.5625f, 0.6875f, 0.8125f, 0.9375f };

enum LockState @private
{
	<* Lock is unlocked. *>
	UNLOCKED,
	<* Lock remains locked, but can be unlocked. *>
	SOFT_LOCK,
	<* Lock is locked forever. *>
	HARD_LOCK,
}

<* The state of a tab drag in progress. *>
struct DragDropState
{
	HoverData hover;
	DragData drag;
	Pos2 pointer;
	<* Is some when the pointer is over rect, f64 holds the time when the lock was last active. *>
	bool has_locked;
	double locked;
}

<* Determines if the hover data implies we're hovering over a tab or the tab title bar. *>
fn bool DragDropState.is_on_title_bar(&self) => self.hover.has_tab;

<*
 Resolve the destination with the icon overlay (`OverlayType.WIDGETS`): drop buttons in the middle of the hovered
 leaf, one per allowed split. Fails with `NOT_FOUND` when no destination is chosen.

 @require !self.is_on_title_bar()
*>
fn TabDestination? DragDropState.resolve_icon_based(&self, Ui* ui, egui_dock::Style* style, AllowedSplits allowed_splits,
	bool windows_allowed, Rect window_bounds)
{
	draw_highlight_rect(self.hover.rect, ui, style);
	bool hovering_buttons = false;
	float total_button_spacing = style.overlay.button_spacing * 2.0f;
	Rect rect = self.hover.rect;
	Pos2 pointer = self.pointer;
	rect = rect.shrink(style.overlay.button_spacing);
	float shortest_side = math::min(math::min((rect.width() - total_button_spacing) / 3.0f,
		(rect.height() - total_button_spacing) / 3.0f), style.overlay.max_button_size);

	bool has_destination = windows_allowed;
	TabDestination destination;
	if (windows_allowed) destination = tab_destination::window(rect::from_min_size(pointer, self.drag.rect.size()));

	Pos2 center = rect.center();
	rect = rect::from_center_size(center, vec2::splat(shortest_side));

	// C3: no centre button over the central node, which takes no tabs.
	if (!self.hover.central && button_ui(rect, ui, &hovering_buttons, pointer, style, false, LEFT))
	{
		switch (self.hover.dst.kind)
		{
			case NODE:
				has_destination = true;
				destination = tab_destination::node(self.hover.dst.node, tab_insert::append());
			case SURFACE:
				has_destination = true;
				destination = tab_destination::empty_surface(self.hover.dst.surface);
			default:
				break;
		}
	}

	foreach (split : (Split[]){ BELOW, RIGHT, ABOVE, LEFT })
	{
		switch
		{
			case allowed_splits == TOP_BOTTOM_ONLY && !split.is_top_bottom(): continue;
			case allowed_splits == LEFT_RIGHT_ONLY && !split.is_left_right(): continue;
			case allowed_splits == NONE: continue;
		}
		float offset_value = shortest_side + style.overlay.button_spacing;
		Vec2 offset_vector;
		switch (split)
		{
			case ABOVE: offset_vector = { 0.0f, -offset_value };
			case BELOW: offset_vector = { 0.0f, offset_value };
			case LEFT: offset_vector = { -offset_value, 0.0f };
			case RIGHT: offset_vector = { offset_value, 0.0f };
		}
		if (button_ui(rect::from_center_size(center + offset_vector, vec2::splat(shortest_side)), ui, &hovering_buttons,
			pointer, style, true, split) && self.hover.dst.kind == NODE)
		{
			has_destination = true;
			destination = tab_destination::node(self.hover.dst.node, tab_insert::split(split));
		}
	}
	bool hovering_rect = self.hover.rect.contains(pointer);
	LockState target_lock_state;
	switch
	{
		case hovering_buttons: target_lock_state = HARD_LOCK;
		case hovering_rect: target_lock_state = SOFT_LOCK;
		default: target_lock_state = UNLOCKED;
	}
	self.update_lock(target_lock_state, style, ui.ctx);
	if (has_destination && destination.kind == WINDOW)
	{
		Rect r = self.window_preview_rect(destination.window_rect);
		Rect rect_bounded = constrain_rect_to_area(ui, r, window_bounds);
		draw_window_rect(rect_bounded, ui, style);
	}
	if (!has_destination) return NOT_FOUND~;
	return destination;
}

<*
 Resolve the destination with highlighted areas (`OverlayType.HIGHLIGHTED_AREAS`, and always over a tab bar): the
 pointer's position in the hovered leaf picks the split, as Rust does. Fails with `NOT_FOUND` when the drop is not
 allowed.
*>
fn TabDestination? DragDropState.resolve_traditional(&self, Ui* ui, egui_dock::Style* style, AllowedSplits allowed_splits,
	bool windows_allowed, Rect window_bounds)
{
	// If windows are not allowed, any hover over a window is immediately disallowed.
	// C3: a dragged window (`NODE` source) gets no new-window destination but may dock into other windows.
	if (!windows_allowed && self.drag.src.kind != NODE && self.hover.dst.surface_address() != surface_index::MAIN)
	{
		return NOT_FOUND~;
	}
	draw_highlight_rect(self.hover.rect, ui, style);

	// Deals with hovers over tab bar and tab titles.
	if (self.hover.has_tab)
	{
		Rect rect = self.hover.tab;
		draw_drop_rect(rect, ui, style);
		LockState target_lock_state = rect.contains(self.pointer) ? SOFT_LOCK : UNLOCKED;
		self.update_lock(target_lock_state, style, ui.ctx);
		return self.hover.dst.as_tab_destination();
	}

	// Main cases, splits, window creations, etc.
	Rect hover_rect = self.hover.rect;
	Pos2 pointer = self.pointer;

	bool has_tab_insertion;
	TabInsert tab_insertion;
	Rect overlay_rect;
	traditional_insertion(hover_rect, pointer, style, allowed_splits, windows_allowed, &has_tab_insertion, &tab_insertion,
		&overlay_rect, !self.hover.central);

	bool has_final;
	TabDestination final_result;
	if (!has_tab_insertion)
	{
		has_final = windows_allowed;
		if (windows_allowed) final_result = tab_destination::window(rect::from_min_size(pointer, self.drag.rect.size()));
	}
	else
	{
		switch (self.hover.dst.kind)
		{
			case SURFACE:
				has_final = true;
				final_result = tab_destination::empty_surface(self.hover.dst.surface);
			case NODE:
				has_final = true;
				final_result = tab_destination::node(self.hover.dst.node, tab_insertion);
			default:
				has_final = false;
		}
	}

	self.update_lock(SOFT_LOCK, style, ui.ctx);

	// Draw the overlay
	if (has_final)
	{
		if (final_result.kind == WINDOW)
		{
			Rect rect = self.window_preview_rect(final_result.window_rect);
			Rect rect_bounded = constrain_rect_to_area(ui, rect, window_bounds);
			draw_window_rect(rect_bounded, ui, style);
		}
		else
		{
			draw_drop_rect(hover_rect.intersect(overlay_rect), ui, style);
		}
		return final_result;
	}
	return NOT_FOUND~;
}

<*
 The pure part of `resolve_traditional` (inlined in Rust): which `TabInsert` (if any, else a new window) the pointer
 position in `hover_rect` selects, and the part of `hover_rect` to highlight for it.

 C3: `append_allowed` is `false` over the central node, which takes no tabs: where the pointer would append, it
 selects a new window when `windows_allowed`, else no insertion at all.
*>
fn void traditional_insertion(Rect hover_rect, Pos2 pointer, egui_dock::Style* style, AllowedSplits allowed_splits,
	bool windows_allowed, bool* has_tab_insertion, TabInsert* tab_insertion, Rect* overlay_rect, bool append_allowed = true)
{
	Pos2 center = hover_rect.center();
	// A reverse lerp of the pointers position relative to the hovered leaf rect.
	// Range is (-0.5, -0.5) to (0.5, 0.5)
	Pos2 a_pos = (Pos2){ emath::inverse_lerp(hover_rect.min.x, hover_rect.max.x, pointer.x)!!,
		emath::inverse_lerp(hover_rect.min.y, hover_rect.max.y, pointer.y)!! } - (Pos2){ 0.5f, 0.5f };

	Rect center_drop_rect = rect::from_center_size(pos2::ZERO, vec2::splat(style.overlay.feel.center_drop_coverage));
	Rect window_drop_rect = rect::from_center_size(pos2::ZERO, vec2::splat(style.overlay.feel.window_drop_coverage));

	// Find out what kind of tab insertion (if any) should be used to move this widget.
	if (append_allowed && center_drop_rect.contains(a_pos))
	{
		*has_tab_insertion = true;
		*tab_insertion = tab_insert::append();
		*overlay_rect = rect::EVERYTHING;
		return;
	}
	if (window_drop_rect.contains(a_pos))
	{
		window_or_append(windows_allowed, has_tab_insertion, tab_insertion, overlay_rect, append_allowed);
		return;
	}
	// Assessing if were above/below the two linear functions x-y=0 and -x-y=0 determines
	// what "diagonal" quadrant were in.
	switch (allowed_splits)
	{
		case ALL: break;
		case LEFT_RIGHT_ONLY: a_pos = { a_pos.x, 0.0f };
		case TOP_BOTTOM_ONLY: a_pos = { 0.0f, a_pos.y };
		case NONE: a_pos = pos2::ZERO;
	}
	if (a_pos.x == 0.0f && a_pos.y == 0.0f)
	{
		window_or_append(windows_allowed, has_tab_insertion, tab_insertion, overlay_rect, append_allowed);
		return;
	}
	*has_tab_insertion = true;
	bool a = a_pos.x - a_pos.y > 0.0f;
	bool b = -a_pos.x - a_pos.y > 0.0f;
	switch
	{
		case a && b:
			*tab_insertion = tab_insert::split(ABOVE);
			*overlay_rect = rect::everything_above(center.y);
		case !a && b:
			*tab_insertion = tab_insert::split(LEFT);
			*overlay_rect = rect::everything_left_of(center.x);
		case a && !b:
			*tab_insertion = tab_insert::split(RIGHT);
			*overlay_rect = rect::everything_right_of(center.x);
		default:
			*tab_insertion = tab_insert::split(BELOW);
			*overlay_rect = rect::everything_below(center.y);
	}
}

fn void window_or_append(bool windows_allowed, bool* has_tab_insertion, TabInsert* tab_insertion, Rect* overlay_rect,
	bool append_allowed) @private
{
	if (windows_allowed || !append_allowed)
	{
		*has_tab_insertion = false;
		*overlay_rect = rect::NOTHING;
	}
	else
	{
		*has_tab_insertion = true;
		*tab_insertion = tab_insert::append();
		*overlay_rect = rect::EVERYTHING;
	}
}

fn void DragDropState.update_lock(&self, LockState target_state, egui_dock::Style* style, Context* ctx)
{
	if (self.has_locked)
	{
		if (target_state == HARD_LOCK) self.locked = ctx.input().time;
		bool window_hold = false;
		if (!self.hover.dst.surface_address().is_main())
		{
			ctx.request_repaint();
			window_hold = self.is_locked(style, ctx);
		}
		if (target_state == UNLOCKED && !window_hold) self.has_locked = false;
	}
	else if (target_state != UNLOCKED)
	{
		self.has_locked = true;
		self.locked = ctx.input().time;
	}
}

<* Whether the destination is locked: it was last active less than `max_preference_time` ago. *>
fn bool DragDropState.is_locked(&self, egui_dock::Style* style, Context* ctx)
{
	if (!self.has_locked) return false;
	float elapsed = (float)(ctx.input().time - self.locked);
	ctx.request_repaint();
	return elapsed < style.overlay.feel.max_preference_time;
}

fn Rect DragDropState.window_preview_rect(&self, Rect rect)
{
	if (self.drag.src.surface_address() == surface_index::MAIN)
	{
		return rect::from_min_size(rect.min, rect.size() * 0.8f);
	}
	return rect;
}

fn Vec2 lerp_vec(Split split, float alpha) @inline @private
{
	if (split.is_top_bottom()) return { alpha, 0.5f };
	return { 0.5f, alpha };
}

// Draws a filled rect describing where a tab will be dropped.
fn void draw_drop_rect(Rect rect, Ui* ui, egui_dock::Style* style) @inline @private
{
	Painter painter = make_overlay_painter(ui);
	painter.rect_filled(rect, corner_radius::ZERO, style.overlay.selection_color);
}

// Draws a stroked rect describing where a tab will be dropped.
fn void draw_window_rect(Rect rect, Ui* ui, egui_dock::Style* style) @inline @private
{
	Painter painter = make_overlay_painter(ui);
	painter.rect_stroke(rect, corner_radius::ZERO, stroke::new(style.overlay.selection_stroke_width,
		style.overlay.selection_color), INSIDE);
}

<* An adapted version of the `egui::Area`s code for restricting an area rect to a bound. *>
fn Rect constrain_rect_to_area(Ui* ui, Rect rect, Rect bounds)
{
	if (rect.width() > bounds.width())
	{
		// Allow overlapping side bars.
		Rect screen_rect = ui.ctx.content_rect();
		bounds.min.x = screen_rect.min.x;
		bounds.max.x = screen_rect.max.x;
	}
	if (rect.height() > bounds.height())
	{
		// Allow overlapping top/bottom bars:
		Rect screen_rect = ui.ctx.content_rect();
		bounds.min.y = screen_rect.min.y;
		bounds.max.y = screen_rect.max.y;
	}

	Pos2 pos = rect.min;

	// Constrain to screen, unless window is too large to fit:
	float margin_x = math::max(rect.width() - bounds.width(), 0.0f);
	float margin_y = math::max(rect.height() - bounds.height(), 0.0f);

	pos.x = math::min(pos.x, bounds.right() + margin_x - rect.width()); // move left if needed
	pos.x = math::max(pos.x, bounds.left() - margin_x); // move right if needed
	pos.y = math::min(pos.y, bounds.bottom() + margin_y - rect.height()); // move right if needed
	pos.y = math::max(pos.y, bounds.top() - margin_y); // move down if needed

	pos = pos.round_to_pixels(ui.ctx.pixels_per_point());

	return rect::from_min_size(pos, rect.size());
}

module egui_dock::tree_component;
import egui_dock;

<* Rust: `TreeComponent::Surface(surface)`. *>
fn TreeComponent surface(SurfaceIndex surface) => { .kind = SURFACE, .surface = surface };

<* Rust: `TreeComponent::Node(path)`. *>
fn TreeComponent node(NodePath path) => { .kind = NODE, .node = path };

<* Rust: `TreeComponent::Tab(path)`. *>
fn TreeComponent tab(TabPath path) => { .kind = TAB, .tab = path };
