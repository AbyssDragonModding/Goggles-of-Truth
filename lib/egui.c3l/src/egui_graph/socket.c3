<*
 Node sockets (Rust: `egui_graph::socket`, src/socket.rs).
*>
module egui_graph;
import emath, ecolor, epaint, egui, std::math @norecurse, std::collections::list;

<* Describes either an input or output (Rust: `socket::SocketKind`). *>
enum SocketKind : char
{
	INPUT,
	OUTPUT,
}

<* Uniquely identifies a socket (Rust: `socket::Socket`). *>
struct Socket
{
	<* The node that owns this socket. *>
	NodeId node;
	<* Whether the socket is an input or output. *>
	SocketKind kind;
	<* The index of the socket of this kind. *>
	sz index;
}

fn bool Socket.equals(self, Socket other) @operator(==) => self.node == other.node && self.kind == other.kind && self.index == other.index;

<* A position and a normal (Rust: the `(egui::Pos2, egui::Vec2)` tuple of socket positions). *>
struct PosNormal
{
	Pos2 pos;
	Vec2 normal;
}

<* `(pos, normal)`. *>
fn PosNormal pos_normal(Pos2 pos, Vec2 normal) => { pos, normal };

<* A socket with its screen position and normal (Rust: `socket::PositionedSocket`). *>
struct PositionedSocket
{
	Socket socket;
	<* Screen-space position of the socket. *>
	Pos2 pos;
	<* The normal of the edge along which this socket resides. *>
	Vec2 normal;
}

<* The response of one socket (Rust: an entry `(usize, &egui::Response)` of `SocketResponses::inputs` / `outputs`). *>
struct SocketResponse
{
	sz index;
	Response response;
}

<*
 Collected `Response`s for all sockets on a node (Rust: `socket::SocketResponses`).

 Each socket is allocated as an interactive widget (with `SENSE_HOVER`), enabling standard egui interactions like
 tooltips and hover detection.

 A node out of view of its graph has no socket responses. The lists are allocated with the frame allocator and live
 until the end of the pass.
*>
struct SocketResponses
{
	SocketResponse[] inputs_;
	SocketResponse[] outputs_;
}

<* The response for the input socket at the given index (Rust: `SocketResponses::input`); `NOT_FOUND` if there is none. *>
fn Response*? SocketResponses.input(&self, sz ix)
{
	foreach (&r : self.inputs_)
	{
		if (r.index == ix) return &r.response;
	}
	return NOT_FOUND~;
}

<* The response for the output socket at the given index (Rust: `SocketResponses::output`); `NOT_FOUND` if there is none. *>
fn Response*? SocketResponses.output(&self, sz ix)
{
	foreach (&r : self.outputs_)
	{
		if (r.index == ix) return &r.response;
	}
	return NOT_FOUND~;
}

<* All input socket responses, `(index, response)`, by index (Rust: `SocketResponses::inputs`). *>
fn SocketResponse[] SocketResponses.inputs(&self) => self.inputs_;

<* All output socket responses, `(index, response)`, by index (Rust: `SocketResponses::outputs`). *>
fn SocketResponse[] SocketResponses.outputs(&self) => self.outputs_;

<*
 The padding from the ends of a node's edge within which its sockets are laid out, as used by `Node` (Rust:
 `socket_padding`).

 Useful for deriving socket positions outside of node instantiation, e.g. when providing socket offsets to the
 automatic layout.
*>
fn float socket_padding(Style* style)
{
	float min_interact_len = math::min(style.spacing.interact_size.x, style.spacing.interact_size.y);
	return (float)style.visuals.window_corner_radius.ne + min_interact_len * 0.5f;
}

<* The radius of the faded semicircle behind a highlighted socket (Rust: `pub(crate) socket::highlight_radius`). *>
fn float highlight_radius(float socket_radius) => f32_max(socket_radius + 4.0f, 4.0f);

<* Adaptive segment count for a semicircle, matching egui's circle tessellation heuristic (halved, since a semicircle spans half the arc). *>
fn sz semicircle_segments(float radius) @private
{
	if (radius <= 2.0f) return 4;
	if (radius <= 5.0f) return 8;
	if (radius < 18.0f) return 16;
	if (radius < 50.0f) return 32;
	return 64;
}

<*
 Paint a filled semicircle facing outward along `normal`.

 The flat edge is perpendicular to `normal` and passes through `center`. The curved part extends outward from `center`
 by `radius` along `normal`.
*>
fn void paint_semicircle(Painter* painter, Allocator allocator, Pos2 center, float radius, Vec2 normal, Color32 color) @private
{
	sz segments = semicircle_segments(radius);
	Vec2 perp = { -normal.y, normal.x };
	Pos2[] pts = alloc::new_array(allocator, Pos2, segments + 1);
	for (sz i = 0; i <= segments; i++)
	{
		float angle = (float)math::PI * (float)i / (float)segments;
		// Trace from +perp through +normal to -perp.
		pts[i] = center + perp * (radius * math::cos(angle)) + normal * (radius * math::sin(angle));
	}
	painter.add(shape::convex_polygon(pts, color, stroke::NONE));
}

<* Which sockets of a node get the highlight (Rust: the `highlight: impl Fn(SocketKind, usize) -> bool` of `socket::paint`). *>
struct SocketHighlight @private
{
	bool has_pressed;
	SocketKind pressed_kind;
	sz pressed_index;
	bool has_closest;
	SocketKind closest_kind;
	sz closest_index;
}

fn bool SocketHighlight.contains(&self, SocketKind kind, sz ix)
	=> (self.has_pressed && self.pressed_kind == kind && self.pressed_index == ix)
	|| (self.has_closest && self.closest_kind == kind && self.closest_index == ix);

<*
 Paint and interact with all sockets for a node (Rust: `pub(crate) socket::show`).

 Extracts the highlight state (pressed/closest socket) from graph memory, then paints each socket as an
 outward-facing semicircle on the socket layer and calls `ui.interact()` to produce per-socket responses.

 By rendering semicircles that only extend outward from the frame border, sockets avoid visual overlap with node
 frames regardless of sublayer ordering.
*>
fn SocketResponses show_sockets(Ui* ui, Id graph_id, NodeId node_id, Id egui_id, LayerId socket_layer,
	NodeSockets* node_sockets, Color32 socket_color, float socket_radius) @private
{
	GraphTempMemory* gmem = memory(ui.ctx, graph_id);
	SocketHighlight hl;
	if (gmem.has_pressed && gmem.pressed.action.kind == SOCKET && gmem.pressed.action.socket.node == node_id)
	{
		hl.has_pressed = true;
		hl.pressed_kind = gmem.pressed.action.socket.kind;
		hl.pressed_index = gmem.pressed.action.socket.index;
	}
	if (gmem.has_closest_socket && gmem.closest_socket.node == node_id)
	{
		bool same_kind_as_pressed = gmem.has_pressed && gmem.pressed.action.kind == SOCKET
			&& gmem.pressed.action.socket.kind == gmem.closest_socket.kind;
		if (!same_kind_as_pressed)
		{
			hl.has_closest = true;
			hl.closest_kind = gmem.closest_socket.kind;
			hl.closest_index = gmem.closest_socket.index;
		}
	}
	return paint_sockets(ui, egui_id, socket_layer, node_sockets, socket_color, socket_radius, &hl);
}

<*
 Paint each socket on `socket_layer` and allocate its hover response (Rust: `pub(crate) socket::paint`).

 The hover responses live on the layer of `ui`, not on `socket_layer`. On a layer above the graph scene, a socket
 response covers egui's hit-test area and hides the scene behind it, so egui gives a press on the socket to the nearby
 node frame.

 `highlight` names the sockets that get the larger, faded semicircle behind them, such as a pressed socket or the
 closest one to the pointer while an edge is in progress (null: none). This is the graph-free half of `show_sockets`.
*>
fn SocketResponses paint_sockets(Ui* ui, Id egui_id, LayerId socket_layer, NodeSockets* node_sockets,
	Color32 socket_color, float socket_radius, SocketHighlight* highlight) @private
{
	Allocator allocator = ui.ctx.frame_allocator();
	float hl_size = highlight_radius(socket_radius);
	float interact_diameter = math::min(ui.spacing().interact_size.x, ui.spacing().interact_size.y);
	Painter painter = ui.painter.with_layer_id(socket_layer);
	SocketResponses out;
	for (int k = 0; k < 2; k++)
	{
		SocketKind kind = k == 0 ? INPUT : OUTPUT;
		SocketPos[] list = kind == INPUT ? node_sockets.inputs_ : node_sockets.outputs_;
		Vec2 normal = kind == INPUT ? input_normal(node_sockets.flow) : output_normal(node_sockets.flow);
		SocketResponse[] responses = alloc::new_array(allocator, SocketResponse, list.len);
		Id id = kind == INPUT ? egui_id.with("in") : egui_id.with("out");
		foreach (i, s : list)
		{
			if (highlight && highlight.contains(kind, s.index))
			{
				paint_semicircle(&painter, allocator, s.pos, hl_size, normal, socket_color.linear_multiply(0.25f));
			}
			paint_semicircle(&painter, allocator, s.pos, socket_radius, normal, socket_color);
			Rect rect = rect::from_center_size(s.pos, vec2::splat(interact_diameter));
			responses[i] = { s.index, ui.interact(rect, id.with_int((ulong)s.index), egui::SENSE_HOVER) };
		}
		if (kind == INPUT)
		{
			out.inputs_ = responses;
		}
		else
		{
			out.outputs_ = responses;
		}
	}
	return out;
}

<* A socket's index and position (Rust: an entry of `NodeSockets`' `BTreeMap<usize, egui::Pos2>`). *>
struct SocketPos
{
	sz index;
	Pos2 pos;
}

<* A socket's index, position and normal (Rust: the `(usize, egui::Pos2, egui::Vec2)` items of `NodeSockets::inputs`). *>
struct IndexedSocket
{
	sz index;
	Pos2 pos;
	Vec2 normal;
}

<*
 Information about the inputs and outputs for a particular node (Rust: `NodeSockets`).

 The socket lists are sorted by index and owned by the allocator the `NodeSockets` was made with (the graph's memory
 for the sockets it records, the frame allocator otherwise).
*>
struct NodeSockets
{
	egui::Direction flow;
	SocketPos[] inputs_;
	SocketPos[] outputs_;
}

<* A copy whose lists are allocated with `allocator`. *>
fn NodeSockets NodeSockets.copy(&self, Allocator allocator)
{
	NodeSockets c = { self.flow, alloc::new_array(allocator, SocketPos, self.inputs_.len), alloc::new_array(allocator, SocketPos, self.outputs_.len) };
	c.inputs_[..] = self.inputs_[..];
	c.outputs_[..] = self.outputs_[..];
	return c;
}

<* Free the lists of a `NodeSockets` made with `allocator`. *>
fn void NodeSockets.free(&self, Allocator allocator)
{
	if (self.inputs_.ptr) alloc::free(allocator, self.inputs_);
	if (self.outputs_.ptr) alloc::free(allocator, self.outputs_);
	self.inputs_ = {};
	self.outputs_ = {};
}

<* Move all sockets by `delta`. *>
fn void NodeSockets.translate(&self, Vec2 delta)
{
	foreach (&s : self.inputs_) s.pos += delta;
	foreach (&s : self.outputs_) s.pos += delta;
}

<* The screen position and normal of the input at the given index (Rust: `NodeSockets::input`); `NOT_FOUND` if there is no input at the given index. *>
fn PosNormal? NodeSockets.input(&self, sz ix)
{
	foreach (s : self.inputs_)
	{
		if (s.index == ix) return { s.pos, input_normal(self.flow) };
	}
	return NOT_FOUND~;
}

<* The screen position and normal of the output at the given index (Rust: `NodeSockets::output`); `NOT_FOUND` if there is no output at the given index. *>
fn PosNormal? NodeSockets.output(&self, sz ix)
{
	foreach (s : self.outputs_)
	{
		if (s.index == ix) return { s.pos, output_normal(self.flow) };
	}
	return NOT_FOUND~;
}

<* The index, position, and normal for each input (Rust: `NodeSockets::inputs`, an iterator). *>
fn IndexedSocket[] NodeSockets.inputs(&self, Allocator allocator = tmem)
{
	IndexedSocket[] out = alloc::new_array(allocator, IndexedSocket, self.inputs_.len);
	foreach (i, s : self.inputs_) out[i] = { s.index, s.pos, input_normal(self.flow) };
	return out;
}

<* The index, position, and normal for each output (Rust: `NodeSockets::outputs`, an iterator). *>
fn IndexedSocket[] NodeSockets.outputs(&self, Allocator allocator = tmem)
{
	IndexedSocket[] out = alloc::new_array(allocator, IndexedSocket, self.outputs_.len);
	foreach (i, s : self.outputs_) out[i] = { s.index, s.pos, output_normal(self.flow) };
	return out;
}

<* The normal of the inputs of a node with the given flow. *>
fn Vec2 input_normal(egui::Direction flow) @private
{
	switch (flow)
	{
		case LEFT_TO_RIGHT: return { -1, 0 };
		case RIGHT_TO_LEFT: return { 1, 0 };
		case TOP_DOWN: return { 0, -1 };
		case BOTTOM_UP: return { 0, 1 };
	}
}

<* The normal of the outputs of a node with the given flow. *>
fn Vec2 output_normal(egui::Direction flow) @private
{
	switch (flow)
	{
		case LEFT_TO_RIGHT: return { 1, 0 };
		case RIGHT_TO_LEFT: return { -1, 0 };
		case TOP_DOWN: return { 0, 1 };
		case BOTTOM_UP: return { 0, -1 };
	}
}
