<*
 The separators between the two halves of a split, and their junctions
 (egui_dock/src/widgets/dock_area/show/separator.rs).

 Drawing, hover and drag (changing `SplitNode.fraction`), arrow keys with Ctrl/Shift, double-click to reset to 0.5,
 the AccessKit `Increment` / `Decrement` / `SetValue` actions, and junctions where perpendicular separators meet
 (dragging one moves all its members).

 The handle and junction types are `pub(super)` in Rust; they are public here so `DockArea` (in the generic module)
 can use them.
*>
module egui_dock;
import egui, emath, ecolor, epaint, std::collections::list, std::math @norecurse, std::sort;

<* The axis a separator moves along. *>
enum SeparatorAxis
{
	<* vertical line, left/right split *>
	X,
	<* horizontal line, top/bottom split *>
	Y,
}

<* A separator drawn this frame (Rust: `pub(super) struct SeparatorHandle`). *>
struct SeparatorHandle
{
	NodePath path;
	SeparatorAxis axis;
	<* Painted rect *>
	Rect separator;
	<* Grab area *>
	Rect interact_rect;
}

<*
 Where perpendicular separators meet (Rust: `pub(super) struct SeparatorJunction`). `members` are indices into the
 handles, allocated with the allocator given to `find_junctions` (the frame allocator in `DockArea`).
*>
struct SeparatorJunction
{
	List{usz} members;
	Rect rect;
}

<* Sort and deduplicate a list of indices (Rust: `sort_unstable` + `dedup`). *>
fn void sort_dedup(List{usz}* list) @private
{
	usz[] view = list.array_view();
	sort::quicksort(view);
	usz n = 0;
	foreach (usz i, v : view)
	{
		if (i == 0 || v != view[n - 1]) view[n++] = v;
	}
	while (list.len() > (sz)n) (void)list.pop();
}

<* Returns the junctions of perpendicular separators. *>
fn SeparatorJunction[] find_junctions(SeparatorHandle[] handles, float merge_distance, Allocator allocator = tmem)
{
	List{usz} x_seps;
	List{usz} y_seps;
	x_seps.init(allocator);
	y_seps.init(allocator);
	foreach (usz i, &h : handles)
	{
		if (h.axis == X)
		{
			x_seps.push(i);
		}
		else
		{
			y_seps.push(i);
		}
	}

	// Filter for perpendicular separators pairs only
	List{SeparatorJunction} junctions;
	junctions.init(allocator);
	foreach (x : x_seps)
	{
		foreach (y : y_seps)
		{
			Rect a = handles[x].interact_rect;
			Rect b = handles[y].interact_rect;
			if (a.intersects(b))
			{
				SeparatorJunction j = { .rect = a.intersect(b) };
				j.members.init(allocator);
				j.members.push(x);
				j.members.push(y);
				junctions.push(j);
			}
		}
	}

	// Merge to a point
	float merge_pad = merge_distance / 2.0f;
	bool merging = true;
	while (merging)
	{
		merging = false;
		for SCAN: (sz a = 0; a < junctions.len(); a++)
		{
			for (sz b = a + 1; b < junctions.len(); b++)
			{
				if (!junctions[a].rect.expand(merge_pad).intersects(junctions[b].rect.expand(merge_pad))) continue;
				SeparatorJunction other = junctions[b];
				junctions.remove_at(b);
				SeparatorJunction* ja = &junctions[a];
				ja.rect = ja.rect.union_(other.rect);
				foreach (m : other.members) ja.members.push(m);
				sort_dedup(&ja.members);
				merging = true;
				break SCAN; // this is needed to recompute `junctions.len()` after `remove()`
			}
		}
	}

	return junctions.array_view();
}

<*
 Returns the index in `handles` of the members of the junction being dragged, if any (`NOT_FOUND` otherwise). Forgets
 the dragged junction when one of its members is gone.
*>
fn usz[]? junction_frozen_members(State* state, SurfaceIndex surf_index, SeparatorHandle[] handles, Allocator allocator = tmem)
{
	if (!state.has_dragged_junction) return NOT_FOUND~;
	JunctionMember[] members = state.dragged_junction.array_view();
	if (members.len == 0 || members[0].path.surface != surf_index) return NOT_FOUND~;

	usz[] resolved = alloc::new_array(allocator, usz, members.len);
	foreach (i, m : members)
	{
		bool found = false;
		foreach (usz j, &handle : handles)
		{
			if (handle.path == m.path && handle.axis == m.axis)
			{
				resolved[i] = j;
				found = true;
				break;
			}
		}
		if (!found)
		{
			state.has_dragged_junction = false;
			return NOT_FOUND~;
		}
	}
	return resolved;
}

<* The union of the crossings of the perpendicular members. *>
fn Rect junction_rect(SeparatorHandle[] handles, usz[] members)
{
	Rect rect = rect::NOTHING;
	foreach (a : members)
	{
		foreach (b : members)
		{
			Rect ra = handles[a].interact_rect;
			Rect rb = handles[b].interact_rect;
			if (handles[a].axis != handles[b].axis && ra.intersects(rb)) rect = rect.union_(ra.intersect(rb));
		}
	}
	return rect;
}

<*
 The offset requested with the arrow keys (with Ctrl/Cmd or Shift held) while the separator has focus, else
 `NOT_FOUND`.
*>
fn Vec2? arrow_key_offset(Ui* ui, Response* response, float step)
{
	bool should_respond = ui.input().modifiers.command || ui.input().modifiers.shift;

	if (response.has_focus())
	{
		// Prevent the default behaviour of removing focus from the separators when the
		// arrow keys are pressed
		ui.ctx.memory().set_focus_lock_filter(response.id, {
			.horizontal_arrows = should_respond,
			.vertical_arrows = should_respond,
			.tab = false,
			.escape = false,
		});
	}

	if (!response.has_focus() || !should_respond) return NOT_FOUND~;

	InputState* i = ui.input();
	if (i.key_pressed(ARROW_UP)) return (Vec2){ 0.0f, -step };
	if (i.key_pressed(ARROW_DOWN)) return (Vec2){ 0.0f, step };
	if (i.key_pressed(ARROW_LEFT)) return (Vec2){ -step, 0.0f };
	if (i.key_pressed(ARROW_RIGHT)) return (Vec2){ step, 0.0f };
	return NOT_FOUND~;
}

<*
 Move the split's fraction by `delta` pixels along `axis`, clamped so both halves keep at least
 `style.extra` pixels.
*>
fn void apply_separator_delta(SplitNode* split, SeparatorAxis axis, Vec2 delta, egui_dock::SeparatorStyle* style)
{
	float range;
	float d;
	switch (axis)
	{
		case X:
			range = split.rect_.width();
			d = delta.x;
		case Y:
			range = split.rect_.height();
			d = delta.y;
	}

	if (range > 0.0f)
	{
		float min = math::min(style.extra / range, 1.0f);
		float max = 1.0f - min;
		float lo = math::min(min, max);
		float hi = math::max(max, min);
		split.fraction = math::clamp(split.fraction + d / range, lo, hi);
	}
}

module egui_dock::dock_state <Tab>;
import egui_dock, egui, emath, ecolor, epaint, std::collections::list, std::math @norecurse, std::sort;

<*
 Attempts to show a separator and returns an `SeparatorHandle` if drawn (else `NOT_FOUND`).

 `fade_style` is Rust's `Option<&Style>` (null: use the dock area's style).

 @require self.dock_state.node_at(path).is_parent()
*>
fn SeparatorHandle? DockArea.show_separator(&self, Ui* ui, NodePath path, egui_dock::Style* fade_style)
{
	Node* node = self.dock_state.node_at(path);
	Rect interact_rect = self.separator_interact_rect(path, fade_style)!;

	egui_dock::Style* style = fade_style ?: &self.style_;
	float pixels_per_point = ui.ctx.pixels_per_point();

	// Rust's `duplicate!` over (Horizontal, x, width, X, Vertical) and (Vertical, y, height, Y, Horizontal).
	bool horizontal = node.kind == HORIZONTAL;
	usz dim = horizontal ? 0 : 1;
	SeparatorAxis sep_axis = horizontal ? X : Y;

	SplitNode* split = &node.split_;
	Rect rect = split.rect_;
	Rect separator = rect;

	Response response = ui.allocate_rect(interact_rect, sense::CLICK_AND_DRAG)
		.on_hover_and_drag_cursor(horizontal ? RESIZE_HORIZONTAL : RESIZE_VERTICAL);

	response.widget_info(fn WidgetInfo(void* user) => widget_info::new(SPLITTER));

	Vec2? arrow_key_offset = egui_dock::arrow_key_offset(ui, &response, style.separator.arrow_key_step_distance);

	float midpoint = rect.min[dim] + rect.size()[dim] * split.fraction;
	separator.min[dim] = egui_dock::map_to_pixel(midpoint - style.separator.width * 0.5f, pixels_per_point,
		&egui_dock::round_f32);
	separator.max[dim] = egui_dock::map_to_pixel(midpoint + style.separator.width * 0.5f, pixels_per_point,
		&egui_dock::round_f32);

	Color32 color;
	if (response.dragged())
	{
		color = style.separator.color_dragged;
	}
	else if (response.hovered() || response.has_focus())
	{
		color = style.separator.color_hovered;
	}
	else
	{
		color = style.separator.color_idle;
	}

	ui.painter.rect_filled(separator, corner_radius::ZERO, color);

	SeparatorHandle handle = { path, sep_axis, separator, interact_rect };

	// Update 'fraction' interaction after drawing separator,
	// otherwise it may overlap on other separator / bodies when
	// shrunk fast.
	InputState* input = ui.input();
	float ak_steps = (float)input.num_accesskit_action_requests(response.id, INCREMENT)
		- (float)input.num_accesskit_action_requests(response.id, DECREMENT);
	bool has_ak_set_value = false;
	float ak_set_value;
	foreach (request : input.accesskit_action_requests(response.id, SET_VALUE))
	{
		if (request.has_data && request.data.kind == NUMERIC_VALUE)
		{
			has_ak_set_value = true;
			ak_set_value = (float)request.data.numeric_value;
			break;
		}
	}
	Vec2 delta = arrow_key_offset ?? response.drag_delta();
	delta[dim] += ak_steps * style.separator.arrow_key_step_distance;
	if (has_ak_set_value)
	{
		delta[dim] += (math::clamp(ak_set_value, 0.0f, 1.0f) - split.fraction) * rect.size()[dim];
	}
	egui_dock::apply_separator_delta(split, sep_axis, delta, &style.separator);

	if (response.double_clicked()) split.fraction = 0.5f;

	// Allow assistive technologies to adjust the separator fraction.
	float fraction = split.fraction;
	float step = style.separator.arrow_key_step_distance / math::max(rect.size()[dim], 1.0f);
	AccessKitNode* ak = ui.ctx.accesskit_node_builder(response.id);
	if (ak)
	{
		ak.set_orientation(horizontal ? AccessKitOrientation.VERTICAL : AccessKitOrientation.HORIZONTAL);
		ak.set_numeric_value(fraction);
		ak.set_min_numeric_value(0.0);
		ak.set_max_numeric_value(1.0);
		ak.set_numeric_value_step(step);
		ak.add_action(INCREMENT);
		ak.add_action(DECREMENT);
		ak.add_action(SET_VALUE);
	}

	return handle;
}

<*
 The grab area of the separator of the split at `path` (the start of Rust's `show_separator`), or `NOT_FOUND` when
 no separator is shown there: the node is not a split, or it is a vertical split with a collapsed child.

 `fade_style` is Rust's `Option<&Style>` (null: use the dock area's style).
*>
fn Rect? DockArea.separator_interact_rect(&self, NodePath path, egui_dock::Style* fade_style)
{
	Node* node = self.dock_state.node_at(path);
	if (!node.is_parent()) return NOT_FOUND~;

	// If either of the children is collapsed, we don't want the user to interact with the separator
	if ((self.dock_state.node_at(path.left_node()).is_collapsed()
		|| self.dock_state.node_at(path.right_node()).is_collapsed()) && node.is_vertical())
	{
		return NOT_FOUND~;
	}

	egui_dock::Style* style = fade_style ?: &self.style_;
	usz dim = node.kind == HORIZONTAL ? 0 : 1;
	Rect separator = node.split_.rect_;
	float midpoint = separator.min[dim] + separator.size()[dim] * node.split_.fraction;
	separator.min[dim] = midpoint - style.separator.width * 0.5f;
	separator.max[dim] = midpoint + style.separator.width * 0.5f;

	Vec2 expand = vec2::ZERO;
	expand[dim] += style.separator.extra_interact_width / 2.0f;
	return separator.expand2(expand);
}

<* The arguments of `show_separator_junction` for the `Area` callback of `show_separator_junctions`. *>
struct JunctionAreaCall @private
{
	DockArea* area;
	State* state;
	SeparatorHandle[] handles;
	SeparatorJunction* junction;
	egui_dock::Style* style;
}

<*
 Show the junctions of the separators of one surface: dragging a junction moves every member separator.

 `fade_style` is Rust's `Option<&Style>` (null: use the dock area's style). C3: with `in_areas` (the main surface of
 `central_pass_through`), each junction is shown in its own `egui::Area` over its grab area, above the separators.
*>
fn void DockArea.show_separator_junctions(&self, Ui* ui, State* state, SurfaceIndex surf_index, SeparatorHandle[] handles,
	egui_dock::Style* fade_style, bool in_areas = false)
{
	egui_dock::Style* style = fade_style ?: &self.style_;
	Allocator allocator = ui.ctx.frame_allocator();
	SeparatorJunction[] found = egui_dock::find_junctions(handles, style.separator.junction_merge_distance, allocator);
	List{SeparatorJunction} junctions;
	junctions.init(allocator);
	foreach (j : found) junctions.push(j);

	// Keep the junction that is being dragged consistent across frames
	if (try frozen = egui_dock::junction_frozen_members(state, surf_index, handles, allocator))
	{
		for (sz i = 0; i < junctions.len();)
		{
			bool shares = false;
			foreach (m : junctions[i].members)
			{
				foreach (f : frozen)
				{
					if (m == f) shares = true;
				}
			}
			if (shares)
			{
				junctions.remove_at(i);
			}
			else
			{
				i++;
			}
		}
		SeparatorJunction j = { .rect = egui_dock::junction_rect(handles, frozen) };
		j.members.init(allocator);
		foreach (f : frozen) j.members.push(f);
		junctions.insert_at(0, j);
	}

	foreach (&junction : junctions)
	{
		if (!in_areas)
		{
			self.show_separator_junction(ui, state, handles, junction, style);
			continue;
		}
		Rect interact_rect = junction.rect.expand(style.separator.extra_interact_width / 2.0f);
		JunctionAreaCall call = { self, state, handles, junction, style };
		Id area_id = self.id_.with("central_mode_junction");
		foreach (m : junction.members) area_id = area_id.with_int((ulong)handles[m].path.node);
		self.show_claim_area(ui, area_id, interact_rect, true, fn (Ui* aui, void* user) {
			JunctionAreaCall* c = user;
			c.area.show_separator_junction(aui, c.state, c.handles, c.junction, c.style);
		}, &call);
	}
}

<* Show one junction of `show_separator_junctions` (the body of Rust's loop over the junctions). *>
fn void DockArea.show_separator_junction(&self, Ui* ui, State* state, SeparatorHandle[] handles, SeparatorJunction* junction,
	egui_dock::Style* style)
{
	Allocator allocator = ui.ctx.frame_allocator();
	Rect interact_rect = junction.rect.expand(style.separator.extra_interact_width / 2.0f);

	// Keying on the members is necessary to keep the drag going in case the tree is
	// restructured between frames.
	NodePath[] paths = alloc::new_array(allocator, NodePath, junction.members.len());
	foreach (i, m : junction.members) paths[i] = handles[m].path;
	sort::quicksort(paths, fn int(NodePath a, NodePath b) {
		if (a.surface != b.surface) return a.surface < b.surface ? -1 : 1;
		if (a.node != b.node) return a.node < b.node ? -1 : 1;
		return 0;
	});
	Id id = self.id_.with("separator_junction");
	foreach (p : paths) id = id.with_int((ulong)p.surface).with_int((ulong)p.node);

	// Junctions should sense click and drags but not focus.
	// NOTE: don't use `Sense::click_and_drag()` here because it sets `Sense::FOCUSABLE` as well.
	Response response = ui.interact(interact_rect, id, { .click, .drag }).on_hover_and_drag_cursor(MOVE);
	response.widget_info(fn WidgetInfo(void* user) => widget_info::new(SPLITTER));
	AccessKitNode* ak = ui.ctx.accesskit_node_builder(response.id);
	if (ak) ak.set_hidden();

	if (response.drag_started())
	{
		state.has_dragged_junction = true;
		state.dragged_junction.len = 0;
		foreach (m : junction.members) state.dragged_junction.push({ handles[m].path, handles[m].axis });
	}

	Vec2? arrow_key_offset = egui_dock::arrow_key_offset(ui, &response, style.separator.arrow_key_step_distance);

	if (response.dragged() || response.hovered() || response.has_focus())
	{
		Color32 color = response.dragged() ? style.separator.color_dragged : style.separator.color_hovered;
		foreach (member : junction.members)
		{
			ui.painter.rect_filled(handles[member].separator, corner_radius::ZERO, color);
		}
	}

	// Each member takes the same offset in pixels, clamped against its own bounds, so
	// members that are only near-aligned keep the offset between them.
	Vec2 delta = arrow_key_offset ?? response.drag_delta();
	bool reset = response.double_clicked();
	foreach (member : junction.members)
	{
		SeparatorHandle handle = handles[member];
		Node* node = self.dock_state.node_at(handle.path);
		if (node.is_parent())
		{
			if (reset)
			{
				node.split_.fraction = 0.5f;
			}
			else
			{
				egui_dock::apply_separator_delta(&node.split_, handle.axis, delta, &style.separator);
			}
		}
	}
}
