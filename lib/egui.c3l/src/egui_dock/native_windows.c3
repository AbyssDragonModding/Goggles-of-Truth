<*
 C3 extension (not in egui_dock): Dear ImGui-style multi-viewport floating windows, see
 `DockArea.windows_leave_bounds`.

 A floating window that leaves the root viewport (the one the dock is shown in, `DockArea.home_viewport`) is shown
 with `Context.show_viewport_immediate` in a viewport of its own. Its `WindowState` keeps its outer rect in desktop
 points (`desktop_rect_`), a stable `ViewportId` and the move / resize in progress (`NativeGrab`).

 Coordinates: the dock works in the root viewport's points. A point `p` of a viewport whose content starts at `o` on
 the desktop (its `ViewportInfo.inner_rect.min`) is `p + o - root_origin` there. The dock's pointer
 (`State.last_hover_pos`) comes from the viewport that holds the mouse button, else from the hovered one
 (`pointer_source`), so the drop targets of the root viewport work while a native window or one of its tabs is
 dragged. During a native window's pass the `State` positions are moved into that viewport's coordinates and back.

 The native windows are no drop targets: whatever their leaves record as the hover target during their pass is
 dropped again (the overlay is drawn in the root viewport only).

 With `DockArea.native_windows_placed_by_system` (Wayland) the system moves and resizes the native windows
 (`StartDrag` / `BeginResize`), `desktop_rect_` only follows what the viewports report (their size, and their position
 when they report one), and a pointer in a native window whose position is unknown is not mapped to the root viewport
 (`DockArea.native_positions_known`): no drop targets are shown for it.
*>
module egui_dock;
import egui, emath;

<*
 Where the content of viewport `id` starts on the desktop, in points: its `ViewportInfo.inner_rect.min`, else its
 `outer_rect.min`, else `fallback`.
*>
fn Pos2 viewport_origin(Context* ctx, ViewportId id, Pos2 fallback)
{
	ViewportInfo* info = ctx.viewport_for(id);
	if (info.has_inner_rect) return info.inner_rect.min;
	if (info.has_outer_rect) return info.outer_rect.min;
	return fallback;
}

<* Does viewport `id` report where it is on the desktop (`ViewportInfo.has_inner_rect` or `has_outer_rect`)? *>
fn bool viewport_reports_position(Context* ctx, ViewportId id)
{
	ViewportInfo* info = ctx.viewport_for(id);
	return info.has_inner_rect || info.has_outer_rect;
}

<* Are two positions or sizes equal? *>
fn bool same_vec2(Vec2 a, Vec2 b) => a.x == b.x && a.y == b.y;

<* A resize grip of a native window: its rect, the edges it moves and its cursor. *>
struct NativeGrip
{
	Rect rect;
	bool west;
	bool east;
	bool north;
	bool south;
	CursorIcon icon;
}

<* The `ResizeDirection` of the edge or corner the grip moves (for `ViewportCommand.BeginResize`). *>
fn ResizeDirection NativeGrip.direction(&self)
{
	switch
	{
		case self.north && self.west: return NORTH_WEST;
		case self.north && self.east: return NORTH_EAST;
		case self.south && self.west: return SOUTH_WEST;
		case self.south && self.east: return SOUTH_EAST;
		case self.north: return NORTH;
		case self.south: return SOUTH;
		case self.west: return WEST;
		default: return EAST;
	}
}

module egui_dock::dock_state <Tab>;
import egui_dock, egui, emath, epaint, std::math @norecurse;

<* The arguments of `show_native_window_surface` and of its viewport's ui. *>
struct NativeWindowCall @private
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
	egui::Frame frame;
	<* Minimized or collapsed: the window's outer height is `fixed_height`. *>
	bool has_fixed_height;
	float fixed_height;
}

<*
 C3 extension (`windows_leave_bounds`): can floating windows leave the root viewport? The option is on and the
 Context shows immediate viewports natively (a renderer is set and `embed_viewports()` is `false`).
*>
fn bool DockArea.native_windows_available(&self, Context* ctx)
	=> self.windows_leave_bounds_ && !ctx.embed_viewports() && ctx.immediate_viewport_renderer != null;

<* Where the content of the native window's viewport starts on the desktop (where it was asked to be if unknown). *>
fn Pos2 DockArea.native_origin(&self, Context* ctx, egui_dock::WindowState* ws)
{
	Pos2 fallback = ws.has_native_shown ? ws.native_shown.min : ws.desktop_rect_.min;
	return egui_dock::viewport_origin(ctx, ws.viewport_id_, fallback);
}

<*
 C3 extension (`native_windows_placed_by_system`): can points of the native window `ws`'s viewport be mapped to the
 root viewport's? Always without the option (a native window that reports no position is taken to be where it was
 asked to be); with it, only when both viewports report their position.
*>
fn bool DockArea.native_positions_known(&self, Context* ctx, egui_dock::WindowState* ws)
{
	if (!self.native_windows_placed_by_system_) return true;
	return egui_dock::viewport_reports_position(ctx, self.home_viewport)
		&& egui_dock::viewport_reports_position(ctx, ws.viewport_id_);
}

<*
 The input the dock's pointer comes from this frame and the offset from its viewport's points to the root
 viewport's: the root viewport while it holds a mouse button (or just let one go), else a native window that does,
 else the root viewport while it has the pointer, else a native window that has it. A native window's input is that
 of its latest pass (the last frame). `mapped` is set to `false` when that input is a native window whose points can't
 be mapped to the root viewport's (`native_positions_known`); it is left alone otherwise.
*>
fn void DockArea.pointer_source(&self, Context* ctx, InputState** input, Vec2* offset, bool* mapped)
{
	InputState* root = ctx.input();
	if (root.pointer.any_down() || root.pointer.any_released()) return;
	InputState* hovered = null;
	Vec2 hovered_offset;
	bool hovered_mapped = true;
	foreach (&surface : self.dock_state.surfaces)
	{
		if (surface.kind != WINDOW) continue;
		egui_dock::WindowState* ws = &surface.window_state;
		if (!ws.native || !ws.has_viewport_id) continue;
		InputState* in = ctx.input_for(ws.viewport_id_);
		Vec2 off = self.native_origin(ctx, ws) - self.root_origin;
		if (in.pointer.any_down() || in.pointer.any_released())
		{
			*input = in;
			*offset = off;
			if (!self.native_positions_known(ctx, ws)) *mapped = false;
			return;
		}
		if (!hovered && @ok(in.pointer.hover_pos()))
		{
			hovered = in;
			hovered_offset = off;
			hovered_mapped = self.native_positions_known(ctx, ws);
		}
	}
	if (hovered && !@ok(root.pointer.hover_pos()))
	{
		*input = hovered;
		*offset = hovered_offset;
		if (!hovered_mapped) *mapped = false;
	}
}

<*
 A tab dragged from the dock was dropped where no drop target is: outside the root viewport's bounds it becomes a
 new floating window at the pointer (which then goes native), if the tab is allowed in windows.
*>
fn void DockArea.tear_off_tab(&self, State* state, DragData source, TabViewer tab_viewer)
{
	if (source.src.kind != TAB || !state.has_last_hover_pos) return;
	Pos2 pointer = state.last_hover_pos;
	if (self.window_bounds_.contains(pointer)) return;
	TabPath path = source.src.tab;
	Node*? node = self.dock_state.node(path.node_path());
	if (catch node) return;
	if (!node.is_leaf() || (sz)path.tab >= node.tabs_count()) return;
	if (!tab_viewer.call_allowed_in_windows(node.leaf_.tab_at(path.tab))) return;
	self.dock_state.detach_tab(path, rect::from_min_size(pointer, source.rect.size()));
}

<*
 Give `ws` a viewport id of its own: derived from the dock area's id and the smallest serial number no other window
 of the dock uses, so it stays the same however the surfaces are renumbered.
*>
fn void DockArea.assign_viewport_id(&self, egui_dock::WindowState* ws)
{
	for (ulong serial = 1; ; serial++)
	{
		ViewportId id = (ViewportId)(ulong)self.id_.with("egui_dock::native_window").with_int(serial);
		bool used = false;
		foreach (&surface : self.dock_state.surfaces)
		{
			egui_dock::WindowState* other = &surface.window_state;
			if (surface.kind == WINDOW && other != ws && other.has_viewport_id && other.viewport_id_ == id) used = true;
		}
		if (used) continue;
		ws.has_viewport_id = true;
		ws.viewport_id_ = id;
		return;
	}
}

<*
 The embedded window of `surf_index` (outer rect `rect`, in the root viewport's points) went past the bounds: show it
 natively from the next frame on (where it was embedded, kept inside the bounds, is remembered for `set_embedded`).
 A window being moved keeps following the root viewport's pointer; with `native_windows_placed_by_system` its viewport
 is sent `StartDrag` on its first frame instead, so the system carries on the move.
*>
fn void DockArea.make_window_native(&self, Context* ctx, SurfaceIndex surf_index, Rect rect, bool dragged)
{
	egui_dock::WindowState* ws = self.dock_state.get_window_state_mut(surf_index)!!;
	ws.has_embedded_rect = true;
	ws.embedded_rect = egui_dock::keep_inside(rect, self.window_bounds_);
	// With `native_windows_placed_by_system` the root viewport's origin is zero when it is unknown: the estimate is
	// the window's rect in the root viewport's points.
	ws.set_native(rect.translate(self.root_origin));
	if (!ws.has_viewport_id) self.assign_viewport_id(ws);
	if (!dragged) return;
	if (self.native_windows_placed_by_system_)
	{
		ws.native_start_drag = true;
		return;
	}
	if (try pointer = ctx.input().pointer.hover_pos())
	{
		ws.native_grab = {
			.kind = MOVE,
			.driver = self.home_viewport,
			.offset = self.root_origin + pointer - ws.desktop_rect_.min,
		};
	}
}

<*
 C3 extension: the window `ws` was put back with `WindowState.set_embedded`: show it as an embedded `egui::Window` at
 its last embedded rect (else where its desktop rect is in the root viewport), kept inside `window_bounds`.
*>
fn void DockArea.reembed_window(&self, egui_dock::WindowState* ws)
{
	ws.embed_requested = false;
	Rect rect;
	if (ws.has_embedded_rect)
	{
		rect = ws.embedded_rect;
	}
	else if (ws.has_desktop_rect)
	{
		rect = ws.desktop_rect_.translate(-self.root_origin);
	}
	else
	{
		return;
	}
	rect = egui_dock::keep_inside(rect, self.window_bounds_);
	ws.set_position(rect.min);
	ws.set_size(rect.size());
	ws.has_screen_rect = true;
	ws.screen_rect = rect;
}

<* Show the native window `ws` as an embedded `egui::Window` again, at the matching position and size. *>
fn void DockArea.embed_native_window(&self, egui_dock::WindowState* ws)
{
	ws.native = false;
	ws.has_native_shown = false;
	ws.native_grab = {};
	if (!ws.has_desktop_rect) return;
	Rect rect = ws.desktop_rect_.translate(-self.root_origin);
	ws.set_position(rect.min);
	ws.set_size(rect.size());
	ws.has_screen_rect = true;
	ws.screen_rect = rect;
}

<* Tell the native window's viewport where `shown` (desktop points) is, if it moved or changed size since last time. *>
fn void DockArea.sync_native_viewport(&self, Context* ctx, egui_dock::WindowState* ws, Rect shown)
{
	if (ws.has_native_shown)
	{
		if (!egui_dock::same_vec2(shown.min, ws.native_shown.min))
		{
			ctx.send_viewport_cmd_to(ws.viewport_id_, viewport_command::outer_position(shown.min));
		}
		if (!egui_dock::same_vec2(shown.size(), ws.native_shown.size()))
		{
			ctx.send_viewport_cmd_to(ws.viewport_id_, viewport_command::inner_size(shown.size()));
		}
	}
	ws.has_native_shown = true;
	ws.native_shown = shown;
}

<* The rect a native window shows: its desktop rect, with the fixed height of a minimized or collapsed window. *>
fn Rect native_shown_rect(egui_dock::WindowState* ws, NativeWindowCall* call) @private
{
	Rect shown = ws.desktop_rect_;
	if (call.has_fixed_height) shown.max.y = shown.min.y + call.fixed_height;
	return shown;
}

<*
 C3 extension (`native_windows_placed_by_system`): follow what the system did to the native window `ws`: its size
 (and its position, if reported) from its viewport's latest pass, into `desktop_rect_`. Sets `shown`, the rect it
 shows (desktop points; only the top `fixed_height` of the OS window for a minimized or collapsed window). Sends the
 pending `StartDrag` of a window just torn off. Returns `false` when the window is embedded again: positions are
 known, no button is down and it is fully inside the root viewport.
*>
fn bool DockArea.follow_system_placement(&self, Context* ctx, egui_dock::WindowState* ws, NativeWindowCall* call, Rect* shown)
{
	// A pending position / size (root viewport's points) only changes the estimate of a window not shown yet.
	if (try position = ws.next_position())
	{
		ws.desktop_rect_ = rect::from_min_size(self.root_origin + position, ws.desktop_rect_.size());
	}
	if (try size = ws.next_size()) ws.desktop_rect_.max = ws.desktop_rect_.min + size;
	ws.new = false;

	bool known = self.native_positions_known(ctx, ws);
	bool button_down = ctx.input().pointer.any_down();
	if (ws.has_native_shown)
	{
		// Its viewport has had a pass: its size, and its position when the integration reports it.
		ViewportInfo* info = ctx.viewport_for(ws.viewport_id_);
		InputState* input = ctx.input_for(ws.viewport_id_);
		if (input.pointer.any_down()) button_down = true;
		if (info.has_inner_rect)
		{
			ws.desktop_rect_ = info.inner_rect;
		}
		else
		{
			if (info.has_outer_rect) ws.desktop_rect_ = rect::from_min_size(info.outer_rect.min, ws.desktop_rect_.size());
			Vec2 size = input.screen_rect.size();
			if (size.x > 0.0f && size.y > 0.0f) ws.desktop_rect_.max = ws.desktop_rect_.min + size;
		}
	}
	*shown = ws.desktop_rect_;
	if (call.has_fixed_height) shown.max.y = math::min(shown.max.y, shown.min.y + call.fixed_height);

	if (known && ws.has_native_shown && !button_down && self.window_bounds_.translate(self.root_origin).contains_rect(*shown))
	{
		self.embed_native_window(ws);
		return false;
	}
	if (ws.native_start_drag)
	{
		ws.native_start_drag = false;
		if (ctx.input().pointer.primary_down()) ctx.send_viewport_cmd_to(ws.viewport_id_, viewport_command::start_drag());
	}
	// What the viewport is created with: kept as it is afterwards, so the integration's builder patch sends no
	// `OuterPosition` / `InnerSize` (a size that followed the reported one would lag a live resize by a frame).
	if (!ws.has_native_shown)
	{
		ws.has_native_shown = true;
		ws.native_shown = ws.desktop_rect_;
	}
	return true;
}

<*
 Show the native window surface `call.surf_index` in its viewport (`Context.show_viewport_immediate`). Returns
 `false`, showing nothing, when the window is back inside the root viewport (no move or resize in progress and fully
 inside the bounds): it is embedded again (`embed_native_window`) and the caller shows it as an `egui::Window`.
 With `native_windows_placed_by_system` the window follows its viewport instead (`follow_system_placement`).
*>
fn bool DockArea.show_native_window_surface(&self, Ui* ui, NativeWindowCall* call)
{
	Context* ctx = ui.ctx;
	egui_dock::WindowState* ws = self.dock_state.get_window_state_mut(call.surf_index)!!;
	if (!ws.has_desktop_rect)
	{
		self.embed_native_window(ws);
		return false;
	}
	if (!ws.has_viewport_id) self.assign_viewport_id(ws);

	Rect shown;
	ViewportBuilder builder = viewport_builder::default_()
		.with_title(call.title.text())
		.with_decorations(false)
		.with_transparent(true);
	if (self.native_windows_placed_by_system_)
	{
		if (!self.follow_system_placement(ctx, ws, call, &shown)) return false;
		builder = builder.with_position(ws.native_shown.min).with_inner_size(ws.native_shown.size());
	}
	else
	{
		if (!self.place_native_window(ctx, ws, call, &shown)) return false;
		builder = builder.with_position(shown.min).with_inner_size(shown.size());
	}
	ws.has_screen_rect = true;
	ws.screen_rect = shown.translate(-self.root_origin);

	// The native window is no drop target: forget what its leaves record. Room in the removal lists, so that pushing
	// to them in the nested pass does not allocate there (an integration may run it in a `@pool` of its own).
	Id hover_id = self.id_.with("hover_data");
	HoverData? saved_hover = ctx.data().get_temp(hover_id, HoverData);
	self.to_remove.reserve(16);
	self.to_detach.reserve(16);
	ctx.show_viewport_immediate(ws.viewport_id_, builder, fn (Ui* vui, ViewportClass class, void* user) {
		NativeWindowCall* c = user;
		c.area.native_window_ui(vui, class, c);
	}, call);
	if (try saved_hover)
	{
		ctx.data().insert_temp(hover_id, saved_hover);
	}
	else
	{
		(void)ctx.data().remove_temp(hover_id, HoverData);
	}
	return true;
}

<*
 Place the native window `ws` (part of `show_native_window_surface`, without `native_windows_placed_by_system`):
 apply a pending position / size, follow a move driven by the root viewport's pointer and tell its viewport where it
 is. Sets `shown_out`, its rect in desktop points. Returns `false` when it is embedded again (fully inside the bounds
 with no move or resize in progress).
*>
fn bool DockArea.place_native_window(&self, Context* ctx, egui_dock::WindowState* ws, NativeWindowCall* call, Rect* shown_out)
{
	State* state = call.state;
	SurfaceIndex surf_index = call.surf_index;

	// A pending position / size (set in the root viewport's points, as for an embedded window).
	if (try position = ws.next_position())
	{
		ws.desktop_rect_ = rect::from_min_size(self.root_origin + position, ws.desktop_rect_.size());
	}
	if (try size = ws.next_size()) ws.desktop_rect_.max = ws.desktop_rect_.min + size;
	// Expanded again after being minimized: back to its height before (as `WindowState.create_window` does).
	if (ws.new && !call.has_fixed_height)
	{
		if (try height = ws.expanded_height())
		{
			ws.desktop_rect_.max.y = ws.desktop_rect_.min.y + height + call.frame.total_margin().sum().y;
		}
	}
	ws.new = false;

	// A move that started while the window was embedded follows the root viewport's pointer.
	if (ws.native_grab.kind != NONE && ws.native_grab.driver == self.home_viewport)
	{
		ws.drive_native_grab(ctx.input(), self.root_origin);
		if (ws.native_grab.kind == MOVE && self.window_drag_docks_ && state.has_window_drag
			&& state.window_drag_leaf.surface == surf_index)
		{
			self.store_window_drag_data(ctx, state);
		}
	}

	Rect shown = native_shown_rect(ws, call);
	if (ws.native_grab.kind == NONE && self.window_bounds_.translate(self.root_origin).contains_rect(shown))
	{
		self.embed_native_window(ws);
		return false;
	}
	self.sync_native_viewport(ctx, ws, shown);
	ws.dragged_ = ws.native_grab.kind == MOVE;
	*shown_out = shown;
	return true;
}

<*
 The rect a native window is drawn in, in its viewport's points: the whole viewport, except with
 `native_windows_placed_by_system` for a minimized or collapsed window (its OS window is not resized): the top
 `fixed_height` of it.
*>
fn Rect native_window_rect(Context* ctx, DockArea* area, NativeWindowCall* c) @private
{
	Rect rect = ctx.content_rect();
	if (area.native_windows_placed_by_system_ && c.has_fixed_height) rect.max.y = math::min(rect.max.y, rect.min.y + c.fixed_height);
	return rect;
}

<*
 The ui of a native window's viewport: the window frame filling the viewport (without the shadow), the window's
 leaves (or its minimized bar) inside, a drag anywhere the contents leave free moves the OS window (and, with
 `window_drag_docks`, docks it), and grips along the edges and corners resize it.
*>
fn void DockArea.native_window_ui(&self, Ui* ui, ViewportClass class, NativeWindowCall* c)
{
	Context* ctx = ui.ctx;
	State* state = c.state;
	if (class == EMBEDDED_WINDOW)
	{
		// Not a native viewport after all (`native_windows_available` said it would be): just the contents.
		if (c.minimized)
		{
			self.minimized_body(ui, c.surf_index, c.fade_style, c.title, c.tab_count);
		}
		else
		{
			self.render_nodes(ui, c.viewer, state, c.surf_index, c.fade_style, c.fade_factor);
		}
		return;
	}
	egui_dock::WindowState*? found = self.dock_state.get_window_state_mut(c.surf_index);
	if (catch found) return;
	egui_dock::WindowState* ws = found;
	ViewportId vp = ws.viewport_id_;
	Rect rect = native_window_rect(ctx, self, c);
	InputState* input = ctx.input();
	Pos2 origin = self.native_origin(ctx, ws);
	Vec2 to_root = origin - self.root_origin;

	// The dock's pointer and drag start, in this viewport's points.
	bool had_hover = state.has_last_hover_pos;
	Pos2 root_hover = state.last_hover_pos;
	Pos2? hover = input.pointer.hover_pos();
	if (input.pointer.any_released()) hover = egui_dock::NOT_FOUND~;
	if (try hover)
	{
		state.has_last_hover_pos = true;
		state.last_hover_pos = hover;
	}
	else
	{
		state.last_hover_pos = root_hover - to_root;
	}
	if (state.has_drag_start) state.drag_start -= to_root;

	// Moving: below everything else (added first), so the contents keep their own drags.
	Id id = self.id_.with("egui_dock::native_window").with_int((ulong)vp);
	Response background = ui.interact(rect, id, egui::SENSE_DRAG);

	egui::Frame frame = c.frame;
	frame.shadow_ = epaint::SHADOW_NONE;
	MarginF32 margin = frame.total_margin();
	Rect content = { rect.min + (Vec2){ margin.left, margin.top }, rect.max - (Vec2){ margin.right, margin.bottom } };
	ui.painter.add(frame.paint(content, ctx.frame_allocator()));
	Ui contents = ui.new_child(egui::ui_builder::new().max_rect(content).id_salt("egui_dock::native_window_contents"));
	if (c.fade_factor != 1.0f) egui_dock::fade_visuals(contents.visuals_mut(), c.fade_factor);
	if (c.minimized)
	{
		self.minimized_body(&contents, c.surf_index, c.fade_style, c.title, c.tab_count);
	}
	else
	{
		self.render_nodes(&contents, c.viewer, state, c.surf_index, c.fade_style, c.fade_factor);
	}

	// The tab viewer may have changed the dock.
	egui_dock::WindowState*? again = self.dock_state.get_window_state_mut(c.surf_index);
	if (try again)
	{
		if (again.native && again.viewport_id_ == vp) self.native_window_handles(ui, again, background, c, origin);
	}

	if (input.viewport().close_requested())
	{
		if (self.native_windows_placed_by_system_)
		{
			// Closed from the desktop: back into the root viewport (it can't be dragged back in there).
			if (try w = self.dock_state.get_window_state_mut(c.surf_index))
			{
				if (w.native && w.viewport_id_ == vp) w.set_embedded();
			}
		}
		else
		{
			self.to_remove.push(tab_removal::window(c.surf_index));
		}
	}

	// Back in the root viewport's points.
	state.has_last_hover_pos = had_hover;
	state.last_hover_pos = root_hover;
	if (state.has_drag_start) state.drag_start += to_root;
}

<*
 The moving and resizing of a native window (part of `native_window_ui`): start a move when `background` starts
 being dragged, add the resize grips (above the contents), follow a move or resize driven by this viewport and tell
 the viewport what changed. With `native_windows_placed_by_system` the system does the move (`StartDrag`) and the
 resize (`BeginResize`); a window moved by the system is never docked (it holds the pointer).
*>
fn void DockArea.native_window_handles(&self, Ui* ui, egui_dock::WindowState* ws, Response background, NativeWindowCall* c, Pos2 origin)
{
	Context* ctx = ui.ctx;
	InputState* input = ctx.input();
	ViewportId vp = ws.viewport_id_;
	Rect rect = native_window_rect(ctx, self, c);
	Pos2 press = input.pointer.get_press_origin() ?? (input.pointer.hover_pos() ?? rect.center());
	bool by_system = self.native_windows_placed_by_system_;

	if (by_system)
	{
		if (self.windows_movable_ && background.drag_started()) ctx.send_viewport_cmd_to(vp, viewport_command::start_drag());
		ws.dragged_ = self.windows_movable_ && background.dragged();
	}
	else if (self.windows_movable_)
	{
		if (background.drag_started() && ws.native_grab.kind == NONE)
		{
			ws.native_grab = { .kind = MOVE, .driver = vp, .offset = origin + press - ws.desktop_rect_.min };
		}
		if (self.window_drag_docks_ && background.dragged() && input.pointer.is_decidedly_dragging())
		{
			self.window_drag(ui, c.state, c.surf_index);
		}
	}

	// The resize grips: the edges, and the corners unless the height is fixed (minimized or collapsed).
	float side = 2.0f * ui.style.interaction.resize_grab_radius_side;
	float corner = math::max(2.0f * ui.style.interaction.resize_grab_radius_corner, side);
	Pos2 a = rect.min;
	Pos2 b = rect.max;
	egui_dock::NativeGrip[8] grips;
	usz grip_count = 0;
	if (c.has_fixed_height)
	{
		grips[grip_count++] = { .rect = { a, { a.x + side, b.y } }, .west = true, .icon = RESIZE_WEST };
		grips[grip_count++] = { .rect = { { b.x - side, a.y }, b }, .east = true, .icon = RESIZE_EAST };
	}
	else
	{
		grips[grip_count++] = { .rect = { { a.x, a.y + corner }, { a.x + side, b.y - corner } }, .west = true, .icon = RESIZE_WEST };
		grips[grip_count++] = { .rect = { { b.x - side, a.y + corner }, { b.x, b.y - corner } }, .east = true, .icon = RESIZE_EAST };
		grips[grip_count++] = { .rect = { { a.x + corner, a.y }, { b.x - corner, a.y + side } }, .north = true, .icon = RESIZE_NORTH };
		grips[grip_count++] = { .rect = { { a.x + corner, b.y - side }, { b.x - corner, b.y } }, .south = true, .icon = RESIZE_SOUTH };
		grips[grip_count++] = { .rect = { a, a + (Vec2){ corner, corner } }, .west = true, .north = true, .icon = RESIZE_NORTH_WEST };
		grips[grip_count++] = { .rect = { { b.x - corner, a.y }, { b.x, a.y + corner } }, .east = true, .north = true, .icon = RESIZE_NORTH_EAST };
		grips[grip_count++] = { .rect = { { a.x, b.y - corner }, { a.x + corner, b.y } }, .west = true, .south = true, .icon = RESIZE_SOUTH_WEST };
		grips[grip_count++] = { .rect = { b - (Vec2){ corner, corner }, b }, .east = true, .south = true, .icon = RESIZE_SOUTH_EAST };
	}
	Id grip_id = self.id_.with("egui_dock::native_window_resize").with_int((ulong)vp);
	for (usz i = 0; i < grip_count; i++)
	{
		egui_dock::NativeGrip* grip = &grips[i];
		Response response = ui.interact(grip.rect, grip_id.with_int((ulong)i), egui::SENSE_DRAG);
		if (response.hovered() || response.dragged()) ctx.set_cursor_icon(grip.icon);
		if (by_system)
		{
			if (response.drag_started()) ctx.send_viewport_cmd_to(vp, viewport_command::begin_resize(grip.direction()));
			continue;
		}
		if (response.drag_started() && ws.native_grab.kind != RESIZE)
		{
			ws.native_grab = {
				.kind = RESIZE,
				.driver = vp,
				.start_pointer = origin + press,
				.start_rect = ws.desktop_rect_,
				.west = grip.west,
				.east = grip.east,
				.north = grip.north,
				.south = grip.south,
			};
		}
	}
	if (by_system) return;

	if (ws.native_grab.kind != NONE && ws.native_grab.driver == vp)
	{
		ws.drive_native_grab(input, origin);
		Rect shown = native_shown_rect(ws, c);
		self.sync_native_viewport(ctx, ws, shown);
		ws.screen_rect = shown.translate(-self.root_origin);
	}
	ws.dragged_ = ws.native_grab.kind == MOVE;
}
