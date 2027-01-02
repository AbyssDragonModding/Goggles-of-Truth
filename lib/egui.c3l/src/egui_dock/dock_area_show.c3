<*
 Showing a `DockArea` (egui_dock/src/widgets/dock_area/show/mod.rs, show/main_surface.rs and
 show/window_surface.rs): `show_inside` (and the C3 convenience `show`), the main surface, the floating window
 surfaces (minimize, collapse, fading while a tab is dragged), the node rectangles and the end-of-frame tab removal
 and undocking.

 The tab bar and tab bodies are in `leaf.c3` (show/leaf.rs), the separators in `separator.c3` (show/separator.rs)
 and the drop overlay in `drag_and_drop.c3`.
*>
module egui_dock::dock_state <Tab>;
import egui_dock, egui, emath, epaint, ecolor, std::collections::list, std::math @norecurse;

<*
 Shows the docking hierarchy inside a `Ui`.

 Consumes the `DockArea` like Rust's `show_inside(mut self, ..)`; the per-frame lists live in the frame allocator.
*>
fn void DockArea.show_inside(self, Ui* ui, TabViewer tab_viewer)
{
	Context* ctx = ui.ctx;
	Allocator allocator = ctx.frame_allocator();
	self.to_remove.init(allocator);
	self.to_detach.init(allocator);

	if (!self.has_style)
	{
		self.has_style = true;
		self.style_ = egui_dock::style::from_egui(&ui.style);
	}
	// C3 styling framework: the stylesheet's dock rules over the style (nothing without a stylesheet).
	self.style_.apply_style_sheet(ui);
	if (!self.has_window_bounds)
	{
		self.has_window_bounds = true;
		self.window_bounds_ = ctx.content_rect();
	}

	State state = egui_dock::state::load(ctx, self.id_);

	// C3 extension (`windows_leave_bounds`): the pointer may be in a native window's viewport; it is followed in the
	// root viewport's coordinates (`pointer_offset` converts from the viewport `pointer_input` belongs to).
	self.native_on = self.native_windows_available(ctx);
	self.home_viewport = ctx.viewport_id();
	self.root_origin = egui_dock::viewport_origin(ctx, self.home_viewport, pos2::ZERO);
	InputState* pointer_input = ctx.input();
	Vec2 pointer_offset = vec2::ZERO;
	// `native_windows_placed_by_system`: `false` when the pointer is in a native window whose position is unknown.
	bool pointer_mapped = true;
	if (self.native_on) self.pointer_source(ctx, &pointer_input, &pointer_offset, &pointer_mapped);
	bool primary_released = pointer_input.pointer.primary_released();

	// Delay hover position one frame. On touch screens hover_pos() is None when any_released()
	if (!pointer_input.pointer.any_released())
	{
		Pos2? hover = pointer_input.pointer.hover_pos();
		state.has_last_hover_pos = @ok(hover);
		if (try hover) state.last_hover_pos = hover + pointer_offset;
	}

	DragData? drag_data = ctx.data().remove_temp(self.id_.with("drag_data"), DragData);
	HoverData? hover_data = ctx.data().remove_temp(self.id_.with("hover_data"), HoverData);
	if (!pointer_mapped)
	{
		// C3 extension: no telling where that pointer is relative to the dock: no drop target, no tear-off.
		state.has_last_hover_pos = false;
		hover_data = egui_dock::NOT_FOUND~;
	}
	// C3 extension (`windows_leave_bounds`): a drag in a native window's viewport is seen released a frame late (its
	// pass runs after this point), when its pass stores no drag data any more: keep this frame's for that frame.
	if (try drag = drag_data)
	{
		if (pointer_input != ctx.input() && pointer_input.pointer.any_down()) ctx.data().insert_temp(self.id_.with("drag_data"), drag);
	}

	if (try source = drag_data)
	{
		if (try hover = hover_data)
		{
			state.set_drag_and_drop(source, hover, ctx, &self.style_);
			TabDestination? tab_dst = self.show_drag_drop_overlay(ui, &state, tab_viewer);
			if (primary_released)
			{
				if (try destination = tab_dst)
				{
					if (state.dnd.drag.src.kind == NODE)
					{
						// C3: a floating window dragged with `window_drag_docks` docks its whole leaf.
						self.dock_window_leaf(state.dnd.drag.src.node, destination);
					}
					else
					{
						assert(state.dnd.drag.src.kind == TAB, "collections of tabs, like surfaces can't be docked (yet)");
						TabPath src = state.dnd.drag.src.tab;
						sz src_tab_count = self.dock_state.node_at(src.node_path()).tabs_count();
						self.dock_state.move_tab(src, destination);
						// unhide tab bar on the source leaf when a tab is dragged out
						if (self.hidable_tab_bars_)
						{
							if (try leaf = self.dock_state.leaf_mut(src.node_path()))
							{
								if (leaf.tabs_.len() < src_tab_count && leaf.tab_bar_hidden) leaf.tab_bar_hidden = false;
							}
						}
					}
				}
			}
		}
		else if (self.native_on && primary_released)
		{
			// C3 extension (`windows_leave_bounds`): a tab dropped outside the root viewport becomes a window there.
			self.tear_off_tab(&state, source, tab_viewer);
		}
	}

	if (primary_released) state.reset_drag();

	SurfaceIndex? fade_surface = self.hovered_window_surface(&state, self.style_.overlay.feel.fade_hold_time, ctx);
	egui_dock::Style fade_style;
	float fade_factor = 1.0f;
	bool fading = @ok(fade_surface);
	if (fading)
	{
		fade_style = self.style_;
		egui_dock::fade_dock_style(&fade_style, self.style_.overlay.surface_fade_opacity);
		fade_factor = self.style_.overlay.surface_fade_opacity;
	}

	foreach (surface_index : self.dock_state.valid_surface_indices(allocator))
	{
		self.show_surface_inside(surface_index, ui, tab_viewer, &state,
			fading ? &fade_style : null, fade_factor, fade_surface ?? surface_index::MAIN);
	}

	// Rust: `self.to_remove.drain(..).rev()`.
	for (sz i = self.to_remove.len(); i > 0; i--)
	{
		TabRemoval removal = self.to_remove[i - 1];
		switch (removal.kind)
		{
			case TAB:
				TabPath path = removal.tab;
				if (removal.forced)
				{
					self.remove_and_free_tab(path);
					break;
				}
				LeafNode*? leaf = self.dock_state.leaf_mut(path.node_path());
				if (catch leaf) break;
				if ((sz)path.tab >= leaf.tabs_.len()) break;
				switch (tab_viewer.call_on_close(leaf.tab_at(path.tab)))
				{
					case CLOSE:
						self.remove_and_free_tab(path);
					case FOCUS:
						leaf.active = path.tab;
						self.has_new_focused = true;
						self.new_focused = path.node_path();
					case IGNORE:
						// no-op
						break;
				}
			case NODE:
				NodePath path = removal.node;
				Node*? node = self.dock_state.node(path);
				if (catch node) break;
				if (!node.is_leaf()) break;
				bool all_tabs_are_closable = true;
				foreach (&tab : node.iter_tabs_mut())
				{
					if (!(tab_viewer.call_is_closeable(tab) && tab_viewer.call_on_close(tab) == CLOSE))
					{
						all_tabs_are_closable = false;
					}
				}
				if (all_tabs_are_closable) self.dock_state.remove_leaf(path);
			case WINDOW:
				SurfaceIndex surface = removal.window;
				if (!self.dock_state.is_surface_valid(surface)) break;
				bool all_tabs_are_closable = true;
				foreach (&node : self.tree_at(surface).iter_mut())
				{
					foreach (&tab : node.iter_tabs_mut())
					{
						if (!(tab_viewer.call_is_closeable(tab) && tab_viewer.call_on_close(tab) == CLOSE))
						{
							all_tabs_are_closable = false;
						}
					}
				}
				if (all_tabs_are_closable) self.dock_state.drop_surface(surface);
		}
	}

	// Rust: `self.to_detach.drain(..).rev()`.
	for (sz i = self.to_detach.len(); i > 0; i--)
	{
		TabPath path = self.to_detach[i - 1];
		Pos2 mouse_pos = state.has_last_hover_pos ? state.last_hover_pos : pos2::ZERO;
		Node*? node = self.dock_state.node(path.node_path());
		if (catch node) continue;
		Vec2 size = { 100.0f, 150.0f };
		if (try rect = node.rect()) size = rect.size();
		self.dock_state.detach_tab(path, rect::from_min_size(mouse_pos, size));
	}

	if (self.has_new_focused) self.dock_state.set_focused_node_and_surface(self.new_focused);

	state.store(ctx, self.id_);
}

<*
 Shows the docking hierarchy over the whole remaining screen (Rust: `DockArea::show`, removed in egui_dock 0.18;
 kept here as a convenience).

 Normally the dock goes in a `CentralPanel` with the central-panel frame and no margin, as the old Rust version
 did. With `pointer_pass_through(true)` (or `central_pass_through(true)`) it is shown in a plain background `Ui`
 over `Context.available_rect` instead: no frame is painted and the space is not marked as used by a panel, so
 `Context.egui_wants_pointer_input()` / `is_pointer_over_egui()` stay `false` where the dock shows nothing.
*>
fn void DockArea.show(self, Context* ctx, TabViewer tab_viewer)
{
	ShowCall call = { &self, tab_viewer };
	if (self.passes_pointer_through())
	{
		Rect rect = ctx.available_rect;
		Ui ui = egui::ui::new(ctx, layer_id::background(), self.id_.with("__dock_area_root"), rect, rect);
		self.show_inside(&ui, tab_viewer);
		return;
	}
	egui::Frame frame = egui::frame::central_panel(&ctx.style).inner_margin(epaint::margin::ZERO);
	(CentralPanel){}.frame(frame).show(ctx, fn (Ui* ui, void* user) {
		ShowCall* c = user;
		c.area.show_inside(ui, c.viewer);
	}, &call);
}

<* The arguments of `show` for the `CentralPanel` callback. *>
struct ShowCall @private
{
	DockArea* area;
	TabViewer viewer;
}

<* Remove the tab at `path` from the dock and free it (Rust drops the removed tab). *>
fn void DockArea.remove_and_free_tab(&self, TabPath path)
{
	if (try tab = self.dock_state.remove_tab(path)) free_tab(&tab);
}

<* The tree of `surface` (Rust: `self.dock_state[surface]`). *>
fn Tree* DockArea.tree_at(&self, SurfaceIndex surface) @inline => self.dock_state.tree_at(surface);

<* The style in use: `fade_style` when it is set, else the dock area's style. *>
fn egui_dock::Style* DockArea.style_or(&self, egui_dock::Style* fade_style) @inline
	=> fade_style ? fade_style : &self.style_;

<*
 Returns the surface being hovered over while windows are fading, or `NOT_FOUND` when they are not fading
 (Rust: `Option<SurfaceIndex>`: "Returns some when windows are fading, and what surface index is being hovered over").
*>
fn SurfaceIndex? DockArea.hovered_window_surface(&self, State* state, float hold_time, Context* ctx)
{
	if (state.has_dnd && state.dnd.is_locked(&self.style_, ctx))
	{
		state.has_window_fade = true;
		state.window_fade_time = ctx.input().time;
		state.window_fade_surface = state.dnd.hover.dst.surface_address();
	}

	if (!state.has_window_fade) return egui_dock::NOT_FOUND~;
	ctx.request_repaint();
	if (hold_time > (float)(ctx.input().time - state.window_fade_time)) return state.window_fade_surface;
	return egui_dock::NOT_FOUND~;
}

<*
 Resolve where a dragged tab would land given it's dropped this frame, fails with `NOT_FOUND` when the resulting
 drop is an invalid move.
*>
fn TabDestination? DockArea.show_drag_drop_overlay(&self, Ui* ui, State* state, TabViewer tab_viewer)
{
	DragDropState* drag_state = &state.dnd;
	egui_dock::Style* style = &self.style_;

	bool deserted_node = false;
	NodeAddress src = drag_state.drag.src.node_address();
	NodeAddress dst = drag_state.hover.dst.node_address();
	if (src.has_node && dst.has_node)
	{
		deserted_node = src.surface == dst.surface && src.node == dst.node
			&& self.tree_at(src.surface).node_at(src.node).tabs_count() == 1;
	}

	// Not all scenarios can house all splits.
	AllowedSplits restricted_splits = drag_state.hover.dst.is_surface() || deserted_node ? AllowedSplits.NONE : AllowedSplits.ALL;
	AllowedSplits allowed_splits = self.allowed_splits_ & restricted_splits;

	bool allowed_in_window;
	if (drag_state.drag.src.kind == NODE)
	{
		// C3: a dragged floating window (`window_drag_docks`) never makes a new window; it may still dock into
		// another window (see `resolve_traditional`). It is no drop target for itself (see `State.is_dragged_window`).
		if (!self.dock_state.is_surface_valid(drag_state.drag.src.node.surface)) return egui_dock::NOT_FOUND~;
		if (drag_state.hover.dst.surface_address() == drag_state.drag.src.node.surface) return egui_dock::NOT_FOUND~;
		allowed_in_window = false;
	}
	else
	{
		assert(drag_state.drag.src.kind == TAB, "collections of tabs, like surfaces, can't be dragged! (yet)");
		TabPath path = drag_state.drag.src.tab;
		Node* src_node = self.dock_state.node_at(path.node_path());
		assert(src_node.is_leaf(), "tab drags can only come from leaf nodes");
		allowed_in_window = tab_viewer.call_allowed_in_windows(src_node.leaf_.tab_at(path.tab));
	}

	if (state.has_last_hover_pos) drag_state.pointer = state.last_hover_pos;

	// C3: the central node takes no tabs, so it gets no centre drop target.
	drag_state.hover.central = drag_state.hover.dst.kind == NODE && self.dock_state.is_central(drag_state.hover.dst.node);

	Rect window_bounds = self.window_bounds_;
	if (style.overlay.overlay_type == HIGHLIGHTED_AREAS || drag_state.is_on_title_bar())
	{
		return drag_state.resolve_traditional(ui, style, allowed_splits, allowed_in_window, window_bounds);
	}
	return drag_state.resolve_icon_based(ui, style, allowed_splits, allowed_in_window, window_bounds);
}

<*
 Show a single surface of a `DockState`.

 `fade_style` is null when no surface fades (Rust: `Option<(&Style, f32, SurfaceIndex)>`); otherwise every surface
 but `fade_surface` is drawn with it and `fade_factor`.
*>
fn void DockArea.show_surface_inside(&self, SurfaceIndex surf_index, Ui* ui, TabViewer tab_viewer, State* state,
	egui_dock::Style* fade_style, float fade_factor, SurfaceIndex fade_surface)
{
	if (surf_index.is_main())
	{
		self.show_root_surface_inside(ui, tab_viewer, state);
	}
	else
	{
		self.show_window_surface(ui, surf_index, tab_viewer, state, fade_style, fade_factor, fade_surface);
	}
}

<*
 Lay out and draw the nodes of a surface: first the rectangles of every split, then the leaves, then the
 separators (so that their "interaction zone" is above the bodies, see `SeparatorStyle.extra_interact_width`).

 `fade_style` is null when the surface does not fade (Rust: `Option<(&Style, f32)>`).
*>
fn void DockArea.render_nodes(&self, Ui* ui, TabViewer tab_viewer, State* state, SurfaceIndex surf_index,
	egui_dock::Style* fade_style, float fade_factor)
{
	// First compute all rect sizes in the node graph.
	Rect max_rect = self.allocate_area_for_root_node(ui, surf_index);
	self.render_nodes_in(ui, tab_viewer, state, surf_index, fade_style, fade_factor, max_rect);
}

<* The second half of `render_nodes`, once the root rect is known (not in Rust: split for the pass-through area). *>
fn void DockArea.render_nodes_in(&self, Ui* ui, TabViewer tab_viewer, State* state, SurfaceIndex surf_index,
	egui_dock::Style* fade_style, float fade_factor, Rect max_rect)
{
	Tree* tree = self.tree_at(surf_index);
	for (sz i = 0; i < tree.len(); i++)
	{
		NodePath path = { surf_index, (NodeIndex)i };
		if (tree.node_at((NodeIndex)i).is_parent()) self.compute_rect_sizes(ui, path, max_rect);
	}

	// Then, draw the bodies of each leaves.
	for (sz i = 0; i < tree.len(); i++)
	{
		NodePath path = { surf_index, (NodeIndex)i };
		if (tree.node_at((NodeIndex)i).is_leaf()) self.show_leaf(ui, state, path, tab_viewer, fade_style, fade_factor);
	}

	// Finally, draw separators so that their "interaction zone" is above
	// bodies (see `SeparatorStyle::extra_interact_width`).
	List{SeparatorHandle} separators;
	separators.init(ui.ctx.frame_allocator());
	for (sz i = 0; i < tree.len(); i++)
	{
		NodePath path = { surf_index, (NodeIndex)i };
		if (tree.node_at((NodeIndex)i).is_parent())
		{
			if (try handle = self.show_separator(ui, path, fade_style)) separators.push(handle);
		}
	}

	if (self.draggable_separator_junctions_)
	{
		self.show_separator_junctions(ui, state, surf_index, separators.array_view(), fade_style);
	}
}

<* The rect of the root node of `surface`, after the padding and the main surface border. *>
fn Rect DockArea.root_rect(&self, Ui* ui, SurfaceIndex surface)
{
	egui_dock::Style* style = &self.style_;
	Rect rect = ui.available_rect_before_wrap();
	if (style.has_dock_area_padding)
	{
		rect.min += style.dock_area_padding.left_top();
		rect.max -= style.dock_area_padding.right_bottom();
	}
	return rect;
}

<* Is the stroke visible at all? (An invisible border paints no shape, see `pointer_pass_through`.) *>
fn bool stroke_is_visible(Stroke stroke) @private => stroke.width > 0.0f && stroke.color.a != 0;

fn Rect DockArea.allocate_area_for_root_node(&self, Ui* ui, SurfaceIndex surface)
{
	egui_dock::Style* style = &self.style_;
	Rect rect = self.root_rect(ui, surface);

	// C3: an invisible border is not painted (Rust adds a shape that tessellates to nothing).
	if (stroke_is_visible(style.main_surface_border_stroke))
	{
		ui.painter.rect_stroke(rect, style.main_surface_border_rounding, style.main_surface_border_stroke, INSIDE);
	}
	if (surface.is_main()) rect = rect.expand(-style.main_surface_border_stroke.width / 2.0f);
	ui.allocate_rect(rect, egui::SENSE_HOVER);

	if (self.tree_at(surface).is_empty()) return rect;
	self.tree_at(surface).node_at(node_index::root()).set_rect(rect);
	return rect;
}

fn void DockArea.compute_rect_sizes(&self, Ui* ui, NodePath path, Rect max_rect)
{
	Node* node = self.dock_state.node_at(path);
	assert(node.is_parent());

	egui_dock::Style* style = &self.style_;
	float pixels_per_point = ui.ctx.pixels_per_point();

	Node* left_node = self.dock_state.node_at(path.left_node());
	Node* right_node = self.dock_state.node_at(path.right_node());
	int left_collapsed_count = left_node.collapsed_leaf_count();
	int right_collapsed_count = right_node.collapsed_leaf_count();
	bool left_collapsed = left_node.is_collapsed();
	bool right_collapsed = right_node.is_collapsed();
	float sep = style.separator.width;

	if ((left_collapsed || right_collapsed) && node.is_vertical())
	{
		Rect rect = node.split_.rect_;
		assert(!rect.any_nan() && rect.is_finite());
		rect = egui_dock::expand_to_pixel(rect, pixels_per_point);

		// A subtree of `n` collapsed leaves stacks `n` tab bars with `n - 1` separators
		// between them; the half separator is the one straddling `border_y` itself.
		float border_y;
		if (left_collapsed)
		{
			// EITHER only left collapsed OR left and right both collapsed
			border_y = rect.min.y + (float)left_collapsed_count * style.tab_bar.height + ((float)left_collapsed_count - 0.5f) * sep;
		}
		else
		{
			// Only right collapsed
			border_y = rect.max.y - ((float)right_collapsed_count * style.tab_bar.height + ((float)right_collapsed_count - 0.5f) * sep);
		}
		float left_separator_border = egui_dock::map_to_pixel(border_y - sep * 0.5f, pixels_per_point, &egui_dock::round_f32);
		float right_separator_border = egui_dock::map_to_pixel(border_y + sep * 0.5f, pixels_per_point, &egui_dock::round_f32);
		Rect left = rect.intersect(rect::everything_above(left_separator_border)).intersect(max_rect);
		Rect right = rect.intersect(rect::everything_below(right_separator_border)).intersect(max_rect);
		left_node.set_rect(left);
		right_node.set_rect(right);
		return;
	}

	// Rust: `duplicate!` over Horizontal (x / width / left_of / right_of) and Vertical (y / height / above / below).
	bool horizontal = node.is_horizontal();
	Rect rect = node.split_.rect_;
	assert(!rect.any_nan() && rect.is_finite());
	rect = egui_dock::expand_to_pixel(rect, pixels_per_point);

	float dim_size = horizontal ? rect.width() : rect.height();
	float min_point = horizontal ? rect.min.x : rect.min.y;
	float midpoint = dim_size > 0.0f ? min_point + dim_size * node.split_.fraction : min_point;

	float left_separator_border = egui_dock::map_to_pixel(midpoint - sep * 0.5f, pixels_per_point, &egui_dock::round_f32);
	float right_separator_border = egui_dock::map_to_pixel(midpoint + sep * 0.5f, pixels_per_point, &egui_dock::round_f32);

	Rect left;
	Rect right;
	if (horizontal)
	{
		left = rect.intersect(rect::everything_left_of(left_separator_border)).intersect(max_rect);
		right = rect.intersect(rect::everything_right_of(right_separator_border)).intersect(max_rect);
	}
	else
	{
		left = rect.intersect(rect::everything_above(left_separator_border)).intersect(max_rect);
		right = rect.intersect(rect::everything_below(right_separator_border)).intersect(max_rect);
	}
	left_node.set_rect(left);
	right_node.set_rect(right);
}

// ----------------------------------------------------------------------------
// main_surface.rs

fn void DockArea.show_root_surface_inside(&self, Ui* ui, TabViewer tab_viewer, State* state)
{
	SurfaceIndex surf_index = surface_index::MAIN;

	if (self.dock_state.main_surface().is_empty())
	{
		Rect rect = ui.available_rect_before_wrap();
		bool contains_pointer;
		if (self.passes_pointer_through())
		{
			// C3 extension: take no space and sense nothing, so the empty main surface claims no pointer.
			contains_pointer = ui.rect_contains_pointer(rect);
		}
		else
		{
			Response response = ui.allocate_rect(rect, egui::SENSE_HOVER);
			contains_pointer = response.contains_pointer();
		}
		if (contains_pointer)
		{
			HoverData hover = { .rect = rect, .dst = tree_component::surface(surf_index) };
			ui.ctx.data().insert_temp(self.id_.with("hover_data"), hover);
		}
		return;
	}

	if (self.passes_pointer_through())
	{
		Tree* main_tree = self.tree_at(surf_index);
		if (self.central_pass_through_ && main_tree.has_central_node())
		{
			self.show_root_surface_around_central(ui, tab_viewer, state);
			return;
		}
		if (main_tree.num_tabs() == 0)
		{
			// C3 extension: a main surface without tabs (e.g. the root leaf of `dock_state::new(allocator, {})`, or
			// after every tab was undocked) is empty space too: show nothing, sense nothing. Dropping a tab here
			// appends it to the root leaf (or, for the central node, splits it).
			Rect rect = ui.available_rect_before_wrap();
			// C3: the root leaf (e.g. the central node) still learns the area it covers.
			Node* root = main_tree.node_at(node_index::root());
			if (root.is_leaf())
			{
				root.set_rect(rect);
				if (root.is_central()) root.leaf_.viewport = rect;
			}
			if (ui.rect_contains_pointer(rect))
			{
				HoverData hover = { .rect = rect };
				hover.dst = main_tree.node_at(node_index::root()).is_leaf()
					? tree_component::node(node_path::MAIN_ROOT)
					: tree_component::surface(surf_index);
				ui.ctx.data().insert_temp(self.id_.with("hover_data"), hover);
			}
			return;
		}
		self.show_root_surface_in_area(ui, tab_viewer, state);
		return;
	}
	self.render_nodes(ui, tab_viewer, state, surf_index, null, 1.0f);
}

<* The arguments of `show_root_surface_in_area` for the `Area` callback. *>
struct RootAreaCall @private
{
	DockArea* area;
	TabViewer viewer;
	State* state;
	Rect rect;
}

<*
 C3 extension (`pointer_pass_through`): show the non-empty main surface in its own `egui::Area` covering exactly
 the root node, in `Order.PANEL_RESIZE_LINE` (above the background, below every window). The background layer
 never claims the pointer, so this area is what makes `Context.wants_pointer_input()` true over the docked tabs
 while it stays false elsewhere. The area senses hover only, so clicks on an empty tab body are not swallowed by it.
*>
fn void DockArea.show_root_surface_in_area(&self, Ui* ui, TabViewer tab_viewer, State* state)
{
	egui_dock::Style* style = &self.style_;
	Rect rect = self.root_rect(ui, surface_index::MAIN);
	if (stroke_is_visible(style.main_surface_border_stroke))
	{
		ui.painter.rect_stroke(rect, style.main_surface_border_rounding, style.main_surface_border_stroke, INSIDE);
	}
	rect = rect.expand(-style.main_surface_border_stroke.width / 2.0f);
	self.tree_at(surface_index::MAIN).node_at(node_index::root()).set_rect(rect);

	RootAreaCall call = { self, tab_viewer, state, rect };
	egui::area::new(self.id_.with("main_surface_area"))
		.order(PANEL_RESIZE_LINE)
		.fixed_pos(rect.min)
		.default_size(rect.size())
		.constrain(false)
		.fade_in(false)
		.interactable(true)
		.sense(egui::SENSE_HOVER)
		.show(ui.ctx, fn (Ui* aui, void* user) {
			RootAreaCall* c = user;
			aui.allocate_rect(c.rect, egui::SENSE_HOVER);
			c.area.render_nodes_in(aui, c.viewer, c.state, surface_index::MAIN, null, 1.0f, c.rect);
		}, &call);
}

<* The arguments of the areas of `show_root_surface_around_central`. *>
struct CentralAreaCall @private
{
	DockArea* area;
	TabViewer viewer;
	State* state;
	NodePath path;
	Rect rect;
	bool has_handle;
	SeparatorHandle handle;
}

<*
 C3 extension (`central_pass_through`): show the main surface around its central node. The node rects are laid out
 as in `render_nodes`; then every leaf but the central node, every separator and every separator junction is shown
 in its own `egui::Area` (see `show_claim_area`) covering just its rect, so egui claims the pointer there and nowhere
 else. The central node adds nothing to `ui` (see `central_leaf`), so the pointer over it is egui's only when a
 window or popup covers it.
*>
fn void DockArea.show_root_surface_around_central(&self, Ui* ui, TabViewer tab_viewer, State* state)
{
	egui_dock::Style* style = &self.style_;
	SurfaceIndex surf_index = surface_index::MAIN;
	Rect max_rect = self.root_rect(ui, surf_index);
	if (stroke_is_visible(style.main_surface_border_stroke))
	{
		ui.painter.rect_stroke(max_rect, style.main_surface_border_rounding, style.main_surface_border_stroke, INSIDE);
	}
	max_rect = max_rect.expand(-style.main_surface_border_stroke.width / 2.0f);
	self.tree_at(surf_index).node_at(node_index::root()).set_rect(max_rect);

	for (sz i = 0; i < self.tree_at(surf_index).len(); i++)
	{
		NodePath path = { surf_index, (NodeIndex)i };
		if (self.dock_state.node_at(path).is_parent()) self.compute_rect_sizes(ui, path, max_rect);
	}

	// The leaves. The tab viewer may change the dock: look every node up again.
	for (sz i = 0; i < self.tree_at(surf_index).len(); i++)
	{
		NodePath path = { surf_index, (NodeIndex)i };
		Node* node = self.dock_state.node_at(path);
		if (!node.is_leaf()) continue;
		if (node.is_central())
		{
			self.show_leaf(ui, state, path, tab_viewer);
			continue;
		}
		Rect rect = node.leaf_.rect_;
		if (rect.width() <= 0.0f || rect.height() <= 0.0f) continue;
		CentralAreaCall call = { .area = self, .viewer = tab_viewer, .state = state, .path = path, .rect = rect };
		self.show_claim_area(ui, self.id_.with("central_mode_leaf").with_int((ulong)i), rect, false, fn (Ui* aui, void* user) {
			CentralAreaCall* c = user;
			aui.expand_to_include_rect(c.rect);
			c.area.show_leaf(aui, c.state, c.path, c.viewer);
		}, &call);
	}

	// The separators, above the leaves (their grab areas overlap the leaves).
	List{SeparatorHandle} separators;
	separators.init(ui.ctx.frame_allocator());
	for (sz i = 0; i < self.tree_at(surf_index).len(); i++)
	{
		NodePath path = { surf_index, (NodeIndex)i };
		Rect? interact_rect = self.separator_interact_rect(path, null);
		if (catch interact_rect) continue;
		CentralAreaCall call = { .area = self, .path = path };
		self.show_claim_area(ui, self.id_.with("central_mode_separator").with_int((ulong)i), interact_rect, true, fn (Ui* aui, void* user) {
			CentralAreaCall* c = user;
			SeparatorHandle? handle = c.area.show_separator(aui, c.path, null);
			c.has_handle = @ok(handle);
			if (try handle) c.handle = handle;
		}, &call);
		if (call.has_handle) separators.push(call.handle);
	}

	if (self.draggable_separator_junctions_)
	{
		self.show_separator_junctions(ui, state, surf_index, separators.array_view(), null, in_areas: true);
	}
}

<*
 C3 extension (`central_pass_through`): show `add_contents` in an `egui::Area` of `Order.PANEL_RESIZE_LINE` (above
 the background, below every window) at `rect`, which the contents must cover. The area senses hover only, so egui
 claims the pointer over `rect` without swallowing clicks. With `on_top` it is moved above the other areas of its
 order (separators over the leaves they overlap). A new area starts with `rect` as its size, skipping the invisible
 sizing pass of a new `Area`, so a leaf that moves to another node index does not blink.
*>
fn void DockArea.show_claim_area(&self, Ui* ui, Id id, Rect rect, bool on_top, UiFn add_contents, void* user)
{
	Context* ctx = ui.ctx;
	LayerId layer = layer_id::new(PANEL_RESIZE_LINE, id);
	if (!ctx.memory().areas.get(id))
	{
		ctx.memory().areas.set_state(layer, { .pivot_pos = rect.min, .size = rect.size(), .has_size = true, .interactable = true });
	}
	egui::area::new(id)
		.order(PANEL_RESIZE_LINE)
		.fixed_pos(rect.min)
		.default_size(rect.size())
		.constrain(false)
		.fade_in(false)
		.interactable(true)
		.sense(egui::SENSE_HOVER)
		.show(ctx, add_contents, user);
	if (on_top) ctx.move_to_top(layer);
}

// ----------------------------------------------------------------------------
// window_surface.rs

<* The arguments of `show_window_surface` for the `Window` callback (Rust: the captures of the closure). *>
struct WindowCall @private
{
	DockArea* area;
	TabViewer viewer;
	State* state;
	SurfaceIndex surf_index;
	float fade_factor;
	egui_dock::Style* fade_style;
	bool minimized;
	WidgetText title;
	sz tab_count;
}

fn void DockArea.show_window_surface(&self, Ui* ui, SurfaceIndex surf_index, TabViewer tab_viewer, State* state,
	egui_dock::Style* fade_style_in, float fade_factor_in, SurfaceIndex fade_surface)
{
	// Construct egui window
	Id id = egui::id::unique(string::tformat("window SurfaceIndex(%d)", (sz)surf_index));
	Rect bounds = self.window_bounds_;
	bool open = true;

	// Calculate fading of the window (if any)
	float fade_factor = 1.0f;
	egui_dock::Style* fade_style = null;
	if (fade_style_in && fade_surface != surf_index)
	{
		fade_factor = fade_factor_in;
		fade_style = fade_style_in;
	}

	// Fade window frame (if necessary)
	egui::Frame frame = egui::frame::window(&ui.style);
	if (fade_factor != 1.0f)
	{
		frame.fill_ = frame.fill_.linear_multiply(fade_factor);
		frame.stroke_.color = frame.stroke_.color.linear_multiply(fade_factor);
		frame.shadow_.color = frame.shadow_.color.linear_multiply(fade_factor);
	}

	float frame_height = frame.total_margin().sum().y;

	egui_dock::WindowState* window_state = self.dock_state.get_window_state_mut(surf_index)!!;
	Tree* tree = self.tree_at(surf_index);

	// Get galley of currently selected node as a window title
	NodeIndex? focused = tree.focused_leaf();
	NodeIndex node_id;
	if (try focused)
	{
		node_id = focused;
	}
	else
	{
		bool found = false;
		foreach (i, &node : tree.iter())
		{
			if (node.is_leaf())
			{
				node_id = (NodeIndex)i;
				found = true;
				break;
			}
		}
		assert(found, "a window surface should never be empty");
	}
	LeafNode* leaf = tree.node_at(node_id).get_leaf_mut()!!;
	WidgetText title = tab_viewer.title(leaf.tab_at(leaf.active))
		.color(ui.visuals().widgets.noninteractive.fg_stroke.color);

	// Iterate through every node in dock_state[surf_index], and sum up the number of tabs in them
	sz tab_count = 0;
	foreach (&node : tree.iter())
	{
		if (node.is_leaf()) tab_count += node.tabs_count();
	}

	float tab_bar_height = self.style_.tab_bar.height;
	float separator_width = self.style_.separator.width;
	bool minimized = window_state.is_minimized();
	bool has_fixed_height = true;
	float fixed_height;
	if (minimized)
	{
		fixed_height = tab_bar_height + frame_height;
	}
	else if (tree.is_collapsed())
	{
		float leaf_count = (float)tree.get_collapsed_leaf_count();
		fixed_height = leaf_count * tab_bar_height + math::max(leaf_count - 1.0f, 0.0f) * separator_width + frame_height;
	}
	else
	{
		has_fixed_height = false;
	}

	// C3 extension (`windows_leave_bounds`): a saved native window that waited for native viewports goes native again.
	if (self.native_on && window_state.native_waiting) window_state.set_native(window_state.desktop_rect_);
	// C3 extension (`windows_leave_bounds`): a window outside the root viewport is shown in a native viewport.
	if (self.native_on && window_state.native)
	{
		NativeWindowCall native = {
			.area = self,
			.viewer = tab_viewer,
			.state = state,
			.surf_index = surf_index,
			.fade_factor = fade_factor,
			.fade_style = fade_style,
			.minimized = minimized,
			.title = title,
			.tab_count = tab_count,
			.frame = frame,
			.has_fixed_height = has_fixed_height,
			.fixed_height = fixed_height,
		};
		if (self.show_native_window_surface(ui, &native)) return;
		// Back inside the root viewport: embedded again, below.
	}
	else if (window_state.native)
	{
		// Native viewports are not available (yet, or any more): embed it at the matching position. With the option on,
		// it waits there and goes native again once they are (the integration may only get them after a few frames).
		bool wait = self.windows_leave_bounds_ && window_state.has_desktop_rect;
		self.embed_native_window(window_state);
		window_state.native_waiting = wait;
	}
	// C3 extension: put back with `WindowState.set_embedded` (or closed from the desktop).
	if (window_state.embed_requested) self.reembed_window(window_state);
	bool first_shown = !window_state.has_screen_rect;

	// Construct egui window
	egui::Window window = window_state.create_window(id, bounds, frame_height, constrain: !self.native_on);
	if (!self.windows_movable_) window = window.movable(false);   // C3 extension: `DockArea.windows_movable`
	if (has_fixed_height)
	{
		window = window.resizable((bool[2]){ true, false }).max_height(fixed_height).min_height(fixed_height);
	}

	WindowCall call = {
		.area = self,
		.viewer = tab_viewer,
		.state = state,
		.surf_index = surf_index,
		.fade_factor = fade_factor,
		.fade_style = fade_style,
		.minimized = minimized,
		.title = title,
		.tab_count = tab_count,
	};
	InnerResponse? response = window.frame(frame).show(ui.ctx, fn (Ui* wui, void* user) {
		WindowCall* c = user;
		// Fade inner ui (if necessary)
		if (c.fade_factor != 1.0f) egui_dock::fade_visuals(wui.visuals_mut(), c.fade_factor);
		if (c.minimized)
		{
			c.area.minimized_body(wui, c.surf_index, c.fade_style, c.title, c.tab_count);
		}
		else
		{
			c.area.render_nodes(wui, c.viewer, c.state, c.surf_index, c.fade_style, c.fade_factor);
		}
	}, &call);

	// C3: fill in the window rect and drag flag, which `WindowState.rect()` / `dragged()` report (Rust declares
	// these fields but never sets them).
	if (try response)
	{
		if (try ws = self.dock_state.get_window_state_mut(surf_index))
		{
			ws.has_screen_rect = true;
			ws.screen_rect = response.response.rect;
			ws.dragged_ = response.response.dragged();
		}
		if (self.window_drag_docks_ && response.response.dragged() && ui.input().pointer.is_decidedly_dragging())
		{
			self.window_drag(ui, state, surf_index);
		}
		// C3 extension: a window waiting to go native that is moved by hand stays where it is put.
		if (window_state.native_waiting && response.response.dragged()) window_state.native_waiting = false;
		// C3 extension (`windows_leave_bounds`): moved past the bounds (or new outside them): native from now on.
		if (self.native_on && !bounds.contains_rect(response.response.rect) && (response.response.dragged() || first_shown))
		{
			self.make_window_native(ui.ctx, surf_index, response.response.rect, response.response.dragged());
		}
	}

	if (!open) self.to_remove.push(tab_removal::window(surf_index));
}

<*
 C3 extension (`window_drag_docks`): the window of `surf_index` is being moved. The first frame picks the leaf that
 docks (the one grabbed, under the pointer, else the focused leaf, else the first) and marks the drag as
 started, so the other surfaces record the drop target under the pointer; every frame stores the `DragData` (a `NODE`
 source) for the next frame's overlay, as `try_initiate_tab_drag` does for tabs. Does nothing while another drag (of a
 tab) is in progress.
*>
fn void DockArea.window_drag(&self, Ui* ui, State* state, SurfaceIndex surf_index)
{
	Context* ctx = ui.ctx;
	if (!state.has_window_drag || state.window_drag_leaf.surface != surf_index)
	{
		if (state.has_drag_start) return; // a tab drag
		Pos2 pointer = ctx.pointer_interact_pos() ?? (state.has_last_hover_pos ? state.last_hover_pos : pos2::ZERO);
		Pos2 origin = ctx.input().pointer.get_press_origin() ?? pointer;
		Tree* tree = self.tree_at(surf_index);
		bool has_first = false;
		bool has_hit = false;
		NodeIndex first;
		NodeIndex hit;
		foreach (i, &node : tree.iter())
		{
			if (!node.is_leaf()) continue;
			if (!has_first)
			{
				has_first = true;
				first = (NodeIndex)i;
			}
			// The window moves with the pointer: the grabbed point of it is under the pointer now.
			if (!has_hit && (node.rect() ?? rect::NOTHING).contains(pointer))
			{
				has_hit = true;
				hit = (NodeIndex)i;
			}
		}
		if (!has_first) return;
		NodeIndex grabbed = first;
		if (has_hit)
		{
			grabbed = hit;
		}
		else if (try focused = tree.focused_leaf())
		{
			// No leaf under the pointer (e.g. the window frame): the focused leaf.
			if ((sz)focused < tree.len() && tree.node_at(focused).is_leaf()) grabbed = focused;
		}
		state.has_drag_start = true;
		state.drag_start = origin;
		state.has_window_drag = true;
		state.window_drag_leaf = { surf_index, grabbed };
	}
	self.store_window_drag_data(ctx, state);
}

<* Store the `DragData` of the window drag in progress (`State.window_drag_leaf`) for the next frame's overlay. *>
fn void DockArea.store_window_drag_data(&self, Context* ctx, State* state)
{
	NodePath leaf = state.window_drag_leaf;
	Node*? node = self.dock_state.node(leaf);
	if (catch node) return;
	if (!node.is_leaf() || node.tabs_count() == 0) return;
	DragData drag_data = { .src = tree_component::node(leaf), .rect = node.rect() ?? rect::NOTHING };
	ctx.data().insert_temp(self.id_.with("drag_data"), drag_data);
}

<*
 C3 extension (`window_drag_docks`): dock the leaf `src` of a dragged floating window at `destination` (see
 `DockState.move_leaf`); a destination on the window's own surface, or a new window, is ignored.
*>
fn void DockArea.dock_window_leaf(&self, NodePath src, TabDestination destination)
{
	Node*? node = self.dock_state.node(src);
	if (catch node) return;
	if (!node.is_leaf()) return;
	switch (destination.kind)
	{
		case WINDOW: return;
		case NODE: if (destination.node.surface == src.surface) return;
		case EMPTY_SURFACE: if (destination.surface == src.surface) return;
	}
	self.dock_state.move_leaf(src, destination);
}

<* The arguments of `minimized_body` for the `horizontal` callback. *>
struct MinimizedCall @private
{
	DockArea* area;
	SurfaceIndex surface_index;
	egui_dock::Style* fade_style;
	WidgetText title;
	sz tab_count;
}

fn void DockArea.minimized_body(&self, Ui* ui, SurfaceIndex surface_index, egui_dock::Style* fade_style,
	WidgetText title, sz tab_count)
{
	MinimizedCall call = { self, surface_index, fade_style, title, tab_count };
	ui.horizontal(fn (Ui* hui, void* user) {
		MinimizedCall* c = user;
		egui_dock::Style* style = c.area.style_or(c.fade_style);
		Rect tabbar_outer_rect;
		hui.allocate_exact_size({ egui_dock::style::TAB_EXPAND_BUTTON_SIZE, style.tab_bar.height }, egui::SENSE_HOVER,
			&tabbar_outer_rect);
		hui.painter.rect_filled(tabbar_outer_rect, style.tab_bar.corner_radius, style.tab_bar.bg_fill);
		c.area.window_expand(hui, c.surface_index, tabbar_outer_rect, c.fade_style);
		egui::label::from_rich(c.title).ui(hui);
		if (c.tab_count > 1)
		{
			RichText more = egui::rich_text::new(string::tformat("+%d", c.tab_count - 1)).color(hui.visuals().weak_text_color());
			egui::label::from_rich(widget_text::from_rich_text(more)).ui(hui);
		}
		hui.allocate_space(hui.available_size());
	}, &call);
}

<* The arguments of the `widget_info` callback of `window_expand`. *>
struct ExpandInfo @private
{
	bool enabled;
	String label;
}

<* Draws the expand window button. *>
fn void DockArea.window_expand(&self, Ui* parent, SurfaceIndex surface_index, Rect tabbar_outer_rect,
	egui_dock::Style* fade_style)
{
	Rect rect = tabbar_outer_rect;

	Ui ui = parent.new_child(egui::ui_builder::new()
		.max_rect(rect)
		.layout(egui::layout::left_to_right(CENTER))
		.id_salt(string::tformat("%d window_expand", (sz)surface_index)));

	Response response = ui.allocate_exact_size(ui.available_size(), egui::SENSE_CLICK, &rect);

	response = response.on_hover_cursor(POINTING_HAND);
	ExpandInfo info = { ui.is_enabled(), self.dock_state.translations.accessibility.expand_window_button };
	response.widget_info(fn (void* user) {
		ExpandInfo* i = user;
		return egui::widget_info::labeled(BUTTON, i.enabled, i.label);
	}, &info);

	egui_dock::Style* style = self.style_or(fade_style);
	Color32 color;
	if (response.hovered() || response.has_focus())
	{
		ui.painter.rect_filled(rect, corner_radius::ZERO, style.buttons.minimize_window_bg_fill);
		color = style.buttons.minimize_window_active_color;
	}
	else
	{
		color = style.buttons.minimize_window_color;
	}

	Rect arrow_rect = rect;
	egui_dock::rect_set_size_centered(&arrow_rect, vec2::splat(egui_dock::style::TAB_EXPAND_ARROW_SIZE));

	draw_chevron_right(&ui, &response, style, color, arrow_rect);

	// Draw button right border.
	ui.painter.vline(rect.right(), rect.y_range(),
		stroke::new(1.0f / ui.ctx.pixels_per_point(), style.buttons.minimize_window_border_color));

	if (response.clicked()) self.window_toggle_minimized(surface_index);
}

<* A convex polygon from three points, copied into the frame allocator (shapes don't copy their points). *>
fn Shape triangle(Allocator allocator, Pos2 a, Pos2 b, Pos2 c, Color32 fill) @private
{
	Pos2[] points = alloc::new_array(allocator, Pos2, 3);
	points[0] = a;
	points[1] = b;
	points[2] = c;
	return shape::convex_polygon(points, fill, stroke::NONE);
}

fn void draw_chevron_right(Ui* ui, Response* response, egui_dock::Style* style, Color32 color, Rect arrow_rect) @private
{
	Allocator allocator = ui.ctx.frame_allocator();
	// Arrow pointing rightwards.
	ui.painter.add(triangle(allocator, arrow_rect.left_top(), arrow_rect.center(), arrow_rect.left_bottom(), color));

	// Chevron pointing rightwards.
	ui.painter.add(triangle(allocator, arrow_rect.center_top(), arrow_rect.right_center(), arrow_rect.center_bottom(), color));
	Color32 cut = response.hovered() || response.has_focus() ? style.buttons.minimize_window_bg_fill : style.tab_bar.bg_fill;
	ui.painter.add(triangle(allocator,
		arrow_rect.center_top().lerp(arrow_rect.center_bottom(), 0.25f),
		arrow_rect.center().lerp(arrow_rect.right_center(), 0.5f),
		arrow_rect.center_top().lerp(arrow_rect.center_bottom(), 0.75f),
		cut));
}

<* Minimize or restore the window of `surf_index` (Rust: `pub(super)`, also used by the leaf's collapse button). *>
fn void DockArea.window_toggle_minimized(&self, SurfaceIndex surf_index)
{
	egui_dock::WindowState*? window_state = self.dock_state.get_window_state_mut(surf_index);
	if (catch window_state) return;
	bool minimized = window_state.is_minimized();
	Tree* surface = self.tree_at(surf_index);

	Node*? root = surface.root_node();
	bool root_collapsed = false;
	if (try root) root_collapsed = root.is_collapsed();

	if (root_collapsed)
	{
		// The window is already fully collapsed,
		// so `expanded_height` has already been set.
		// We don't need to set `new` either.
		window_state.toggle_minimized();
	}
	else if (minimized)
	{
		window_state.set_new(true);
		window_state.toggle_minimized();
	}
	else
	{
		float surface_height = 0.0f;
		if (try root)
		{
			if (try r = root.rect()) surface_height = r.height();
		}
		window_state.set_expanded_height(surface_height);
		window_state.toggle_minimized();
	}
}
