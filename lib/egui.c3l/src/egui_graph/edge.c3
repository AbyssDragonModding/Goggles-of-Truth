<*
 The edge widget (Rust: `egui_graph::edge`, src/edge.rs).
*>
module egui_graph;
import emath, ecolor, epaint, egui, std::math @norecurse;

<* An index of a node's input or output socket (Rust: `edge::SocketIx`). *>
alias SocketIx = sz;
<* An index of a node's input socket (Rust: `edge::InputIx`). *>
alias InputIx = SocketIx;
<* An index of a node's output socket (Rust: `edge::OutputIx`). *>
alias OutputIx = SocketIx;

<*
 A simple bezier-curve Edge widget (Rust: `Edge`). Make one with `edge::new`.

 Handles interaction (selection, deselection, deletion) and painting the bezier curve.

 By default, the stroke for each state is adopted from the egui visuals:

 - Selected: `ui.visuals().selection.stroke`.
 - Hovered: `ui.visuals().widgets.hovered.fg_stroke`.
 - Otherwise: `ui.visuals().widgets.noninteractive.fg_stroke`.

 Each of these may be overridden per-edge via `Edge.selected_stroke`, `Edge.hovered_stroke` and `Edge.stroke`.
*>
struct Edge
{
	EdgeKey edge;
	Pos2[] waypoints_;
	float distance_per_point_;
	EdgeShape shape_;
	bool has_stroke;
	Stroke stroke_;
	bool has_hovered_stroke;
	Stroke hovered_stroke_;
	bool has_selected_stroke;
	Stroke selected_stroke_;
	bool* selected;
}

<*
 A response returned from the `Edge` widget (Rust: `EdgeResponse`, which derefs to the `egui::Response`; here use
 `response`).

 Similar to `Response`, however as there's no clear rectangular space allocated to the edge, we use a more minimal
 custom response.
*>
struct EdgeResponse
{
	Response response;
	bool changed_;
	bool deleted_;
	<* The path of the edge, or none if either socket does not exist (frame allocated). *>
	bool has_path;
	Path path;
	<* The pointer position, from which to find the closest point on the path. *>
	Pos2 pointer;
	float distance_per_point;
}

<*
 The resolved inputs for painting an edge, handed to the closure given to `Edge.show_with` (Rust: `EdgePaintCtx`).

 All coordinates share the layer-local space of the edge's sockets.
*>
struct EdgePaintCtx
{
	<* The edge's piecewise-cubic bezier path. *>
	Path* path;
	<* The path flattened at the edge's distance-per-point, ready for `shape::line` (frame allocated). *>
	Pos2[] points;
	<* Whether the edge is currently selected. *>
	bool selected;
	<* Whether the edge is hover-highlighted, including the highlight shown while a pending selection rectangle covers the edge. *>
	bool hovered;
	<* The stroke default painting would use for the current state, with the per-edge stroke overrides applied and falling back to the egui visuals. *>
	Stroke stroke;
}

<* Paints an edge (Rust: `impl FnOnce(&mut egui::Ui, EdgePaintCtx)`). *>
alias EdgePaintFn = fn void(Ui* ui, EdgePaintCtx* cx, void* user);

<* The kind of an `EdgeShape`. *>
enum EdgeShapeKind : char
{
	<*
	 A curve whose handles leave the sockets along their normals. Each handle is `curvature` times half the distance
	 between the sockets, and at most `max_handle` long, so an edge between distant nodes does not swing far out. A
	 `curvature` of `0.0` gives a straight line.
	*>
	BEZIER,
	<*
	 A curve whose handles follow how far the edge runs along the flow, not across it, so a long run across the flow
	 stays flat. Each handle is `curvature` times the run along the flow, taken as at least `min_span` so a near-level
	 edge still bends. An edge that runs back against the flow takes `curvature` times `min_span` plus its run back,
	 and loops around. A `curvature` of `0.0` gives a straight line.
	*>
	FLOW,
	<*
	 Straight runs along the flow, across it at the midpoint, and along it again, with corners rounded to `radius`. An
	 edge that runs back against the flow steps around. See `path::step_via`.
	*>
	STEP,
}

<*
 How an edge runs from its output socket to its input socket (Rust: `EdgeShape`, an enum with data: `curvature` and
 `max_handle` belong to `BEZIER`, `curvature` and `min_span` to `FLOW`, `radius` to `STEP`).

 Every shape leaves each socket along the socket's normal, so an edge between sockets that line up along the flow is
 straight in each shape. Make one with `edge_shape::bezier`, `edge_shape::flow`, `edge_shape::step` (or the `_with`
 variants); a zeroed value is not valid, use `edge_shape::DEFAULT`.
*>
struct EdgeShape
{
	EdgeShapeKind kind;
	float curvature;
	float max_handle;
	float min_span;
	float radius;
}

fn bool EdgeShape.equals(self, EdgeShape other) @operator(==)
{
	if (self.kind != other.kind) return false;
	switch (self.kind)
	{
		case BEZIER: return self.curvature == other.curvature && self.max_handle == other.max_handle;
		case FLOW: return self.curvature == other.curvature && self.min_span == other.min_span;
		case STEP: return self.radius == other.radius;
	}
}

struct FlowHandle @private
{
	float curvature;
	float min_span;
	Vec2 flow;
}

struct BezierHandle @private
{
	float factor;
	float max_handle;
}

<*
 The path of an edge of this shape from the output socket `a` to the input socket `b`, each a position and normal,
 through `waypoints` (Rust: `EdgeShape::path`).
*>
fn Path EdgeShape.path(self, PosNormal a, Pos2[] waypoints, PosNormal b, Allocator allocator = tmem)
{
	switch (self.kind)
	{
		case BEZIER:
			BezierHandle h = { math::clamp(self.curvature, 0.0f, 1.0f) * cubic::MAX_CURVATURE_FACTOR, self.max_handle };
			return path::curve_via(a, waypoints, b, fn float(Vec2 chord, void* user) {
				BezierHandle* h = user;
				return f32_min(chord.length() * h.factor, h.max_handle);
			}, &h, allocator);
		case FLOW:
			FlowHandle h = { math::clamp(self.curvature, 0.0f, 1.0f), self.min_span, a.normal };
			return path::curve_via(a, waypoints, b, fn float(Vec2 chord, void* user) {
				FlowHandle* h = user;
				float along = chord.dot(h.flow);
				return along >= 0.0f ? h.curvature * f32_max(along, h.min_span) : h.curvature * (h.min_span - along);
			}, &h, allocator);
		case STEP:
			return path::step_via(a, waypoints, b, self.radius, allocator);
	}
}

<*
 Thread the edge's curve through the given intermediate waypoints, ordered from the output socket toward the input
 socket (Rust: `Edge::waypoints`).

 Use this with the corridor routes produced by the automatic layout (`EdgeRoutes`, from `layout_routed`) to keep long
 edges from passing over unrelated nodes. Waypoints share the node layout's coordinate space. The slice is borrowed.

 Routes are only meaningful while node positions match the layout that produced them - when nodes are arranged freely
 instead, omit the waypoints so edges fall back to direct curves.

 Default: none (a single curve directly between the sockets).
*>
fn Edge Edge.waypoints(self, Pos2[] waypoints)
{
	self.waypoints_ = waypoints;
	return self;
}

<*
 The distance-per-point used to render the bezier curve path (Rust: `Edge::distance_per_point`).

 This path is also used to check for selection interaction. The smaller the distance, the higher-quality rendering and
 interactions will be, at the cost of performance.

 Default: `edge::DEFAULT_DISTANCE_PER_POINT`
*>
fn Edge Edge.distance_per_point(self, float dist)
{
	self.distance_per_point_ = dist;
	return self;
}

<* How the edge runs between its sockets (Rust: `Edge::shape`). Default: `edge_shape::DEFAULT`. *>
fn Edge Edge.shape(self, EdgeShape shape)
{
	self.shape_ = shape;
	return self;
}

<* Override the stroke used when the edge is in its default (unselected, unhovered) state (Rust: `Edge::stroke`). Default: `ui.visuals().widgets.noninteractive.fg_stroke`. *>
fn Edge Edge.stroke(self, Stroke stroke)
{
	self.has_stroke = true;
	self.stroke_ = stroke;
	return self;
}

<* Override the stroke used when the edge is hovered (Rust: `Edge::hovered_stroke`). Default: `ui.visuals().widgets.hovered.fg_stroke`. *>
fn Edge Edge.hovered_stroke(self, Stroke stroke)
{
	self.has_hovered_stroke = true;
	self.hovered_stroke_ = stroke;
	return self;
}

<* Override the stroke used when the edge is selected (Rust: `Edge::selected_stroke`). Default: `ui.visuals().selection.stroke`. *>
fn Edge Edge.selected_stroke(self, Stroke stroke)
{
	self.has_selected_stroke = true;
	self.selected_stroke_ = stroke;
	return self;
}

<* Process any user interaction with the edge and present it (Rust: `Edge::show`). *>
fn EdgeResponse Edge.show(&self, EdgesCtx* ectx, Ui* ui)
{
	return self.show_with(ectx, ui, fn void(Ui* ui, EdgePaintCtx* cx, void* user) {
		ui.painter.add(shape::line(cx.points, cx.stroke));
	});
}

<*
 As `Edge.show`, but painting the edge via `paint` instead of the default solid line (Rust: `Edge::show_with`).

 Interaction (hover, selection, deletion) is identical to `Edge.show`. The `paint` closure receives the resolved paint
 inputs - see `EdgePaintCtx`. It is not called when either socket position is unavailable, in which case there is
 nothing to paint. It is also not called when the edge is outside the visible area of the graph.
*>
fn EdgeResponse Edge.show_with(&self, EdgesCtx* ectx, Ui* ui, EdgePaintFn paint, void* user = null)
{
	Allocator allocator = ui.ctx.frame_allocator();
	EdgeKey e = self.edge;
	// Get the mouse position for computing the closest point on the edge.
	Response ui_response = scene_response(ui);
	Pos2 mouse_pos = ui_response.interact_pointer_pos() ?? ui_response.hover_pos() ?? pos2::ZERO;

	// Retrieve the location and direction of the node sockets. If either socket position is unavailable (e.g. sparse
	// explicit layout), skip rendering entirely.
	Id edge_id = ui.id.with("edge").with_int((ulong)e.a).with_int((ulong)e.output).with_int((ulong)e.b).with_int((ulong)e.input);
	PosNormal a_out;
	PosNormal b_in;
	if (!ectx.edge_sockets(e, &a_out, &b_in))
	{
		Response response = ui.interact(rect::NOTHING, edge_id, egui::SENSE_CLICK);
		return { .response = response, .pointer = mouse_pos, .distance_per_point = self.distance_per_point_ };
	}

	Path path = self.shape_.path(a_out, self.waypoints_, b_in, allocator);

	// The curve lies within the bounds of its control points. Only flatten the curve to paint it within the visible
	// area, or to find its point closest to a pointer within reach.
	float select_dist = ui.style.interaction.interact_radius;
	Rect reach = path.max_bounds().expand(select_dist);
	bool near_pointer = reach.contains(mouse_pos);
	bool visible = ui.clip_rect().intersects(reach);
	Pos2[] pts = visible || near_pointer ? path.flatten(self.distance_per_point_, allocator) : {};

	// Create a per-edge response for interaction and context menu support. The interact area follows the mouse along
	// the edge curve.
	Rect interact_rect = rect::NOTHING;
	if (near_pointer && pts.len > 0)
	{
		Pos2 closest = pts[0];
		foreach (p : pts[1..])
		{
			if (total_cmp(p.distance_sq(mouse_pos), closest.distance_sq(mouse_pos)) < 0) closest = p;
		}
		interact_rect = rect::from_center_size(closest, vec2::splat(select_dist * 2.0f));
	}
	Response response = ui.interact(interact_rect, edge_id, egui::SENSE_CLICK);

	// Determine if edge interactions should be processed. Disable when drawing a new edge or when close to a socket.
	bool edge_in_progress = ectx.edge_in_progress;
	bool can_interact = !edge_in_progress && !ectx.has_closest_socket;
	bool clicked = can_interact && response.clicked();

	// Check if the edge intersects the selection rectangle.
	bool under_selection_rect = ectx.has_selection_rect && path.intersects_rect(self.distance_per_point_, ectx.selection_rect);

	// Handle selection state changes.
	InputState* input = ui.input();
	bool old_selected = *self.selected;
	if (*self.selected)
	{
		// Deselect if: edge drawing started, ctrl+click, or click elsewhere without ctrl.
		if (edge_in_progress || (clicked && input.modifiers.ctrl) || (input.pointer.primary_pressed() && !input.modifiers.ctrl))
		{
			*self.selected = false;
		}
	}
	else if (clicked || (under_selection_rect && input.modifiers.shift && input.pointer.primary_released()))
	{
		*self.selected = true;
	}

	// Check if the edge was deleted (skip when immutable).
	bool deleted = false;
	if (!ectx.immutable && *self.selected && !ui.ctx.egui_wants_keyboard_input())
	{
		if (input.key_pressed(DELETE) || input.key_pressed(BACKSPACE)) deleted = true;
	}

	// Determine hover styling (additional conditions beyond response.hovered()).
	bool show_hover = can_interact && response.hovered()
		&& (!input.pointer.primary_down() || input.pointer.could_any_button_be_click());

	// Paint the edge if it is within the visible area.
	bool hovered = show_hover || (under_selection_rect && input.modifiers.shift);
	Stroke stroke;
	if (*self.selected)
	{
		stroke = self.has_selected_stroke ? self.selected_stroke_ : ui.style.visuals.selection.stroke;
	}
	else if (hovered)
	{
		stroke = self.has_hovered_stroke ? self.hovered_stroke_ : ui.style.visuals.widgets.hovered.fg_stroke;
	}
	else
	{
		stroke = self.has_stroke ? self.stroke_ : ui.style.visuals.widgets.noninteractive.fg_stroke;
	}
	if (visible)
	{
		EdgePaintCtx cx = { &path, pts, *self.selected, hovered, stroke };
		paint(ui, &cx, user);
	}

	return {
		.response = response,
		.changed_ = old_selected != *self.selected,
		.deleted_ = deleted,
		.has_path = true,
		.path = path,
		.pointer = mouse_pos,
		.distance_per_point = self.distance_per_point_,
	};
}

<* Whether or not the edge selected state changed (Rust: `EdgeResponse::changed`). *>
fn bool EdgeResponse.changed(&self) => self.changed_;

<* The edge was selected while `Delete` or `Backspace` were pressed (Rust: `EdgeResponse::deleted`). *>
fn bool EdgeResponse.deleted(&self) => self.deleted_;

<*
 The position on the edge closest to the pointer (Rust: `EdgeResponse::closest_point`).

 This is found on each call. It is `pos2::ZERO` if either socket of the edge does not exist.
*>
fn Pos2 EdgeResponse.closest_point(&self)
{
	if (!self.has_path) return pos2::ZERO;
	return self.path.closest_point(self.distance_per_point, self.pointer);
}

<* Constructors and constants of `Edge` (Rust: `impl Edge`). *>
module egui_graph::edge;
import egui_graph;

<* Rust: `Edge::DEFAULT_DISTANCE_PER_POINT`. *>
const float DEFAULT_DISTANCE_PER_POINT = 5.0f;

<* An edge from node `a`'s output socket to node `b`'s input socket (Rust: `Edge::new((a, output), (b, input), &mut selected)`). *>
fn Edge new(NodeId a, OutputIx output, NodeId b, InputIx input, bool* selected)
{
	return {
		.edge = { a, output, b, input },
		.distance_per_point_ = DEFAULT_DISTANCE_PER_POINT,
		.shape_ = edge_shape::DEFAULT,
		.selected = selected,
	};
}

<* Constructors and constants of `EdgeShape` (Rust: `impl EdgeShape`). *>
module egui_graph::edge_shape;
import egui_graph;

<* The `max_handle` of `edge_shape::bezier` (Rust: `EdgeShape::DEFAULT_MAX_HANDLE`). *>
const float DEFAULT_MAX_HANDLE = 50.0f;
<* The `min_span` of `edge_shape::flow` (Rust: `EdgeShape::DEFAULT_MIN_SPAN`). *>
const float DEFAULT_MIN_SPAN = 24.0f;
<* The `radius` of `edge_shape::step` (Rust: `EdgeShape::DEFAULT_RADIUS`). *>
const float DEFAULT_RADIUS = 10.0f;

<*
 The default: a `BEZIER` of `cubic::DEFAULT_CURVATURE` with handles of at most `DEFAULT_MAX_HANDLE` (Rust:
 `EdgeShape::DEFAULT`, also `Default`).
*>
const EdgeShape DEFAULT = { .kind = BEZIER, .curvature = cubic::DEFAULT_CURVATURE, .max_handle = DEFAULT_MAX_HANDLE };

<* A `BEZIER` of `curvature`, with a `max_handle` of `DEFAULT_MAX_HANDLE` (Rust: `EdgeShape::bezier`). *>
fn EdgeShape bezier(float curvature) => { .kind = BEZIER, .curvature = curvature, .max_handle = DEFAULT_MAX_HANDLE };

<* A `BEZIER` with both fields given (Rust: `EdgeShape::Bezier { curvature, max_handle }`). *>
fn EdgeShape bezier_with(float curvature, float max_handle) => { .kind = BEZIER, .curvature = curvature, .max_handle = max_handle };

<* A `FLOW` of `curvature`, with a `min_span` of `DEFAULT_MIN_SPAN` (Rust: `EdgeShape::flow`). *>
fn EdgeShape flow(float curvature) => { .kind = FLOW, .curvature = curvature, .min_span = DEFAULT_MIN_SPAN };

<* A `FLOW` with both fields given (Rust: `EdgeShape::Flow { curvature, min_span }`). *>
fn EdgeShape flow_with(float curvature, float min_span) => { .kind = FLOW, .curvature = curvature, .min_span = min_span };

<* A `STEP` with corners of `DEFAULT_RADIUS` (Rust: `EdgeShape::step`). *>
fn EdgeShape step() => { .kind = STEP, .radius = DEFAULT_RADIUS };

<* A `STEP` with corners of `radius` (Rust: `EdgeShape::Step { radius }`). *>
fn EdgeShape step_with(float radius) => { .kind = STEP, .radius = radius };
