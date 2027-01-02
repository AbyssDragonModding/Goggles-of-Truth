<*
 The default node widget (Rust: `egui_graph::node`, src/node.rs).
*>
module egui_graph;
import emath, ecolor, epaint, egui, std::math @norecurse;

<*
 A unique identifier for a node within a graph (Rust: `NodeId(pub u64)`).

 This is decoupled from `Id` to allow node identity to remain stable even when the graph's egui ID context changes
 (e.g., when viewing the same graph through different heads or paths). Make one with `node_id::new` (a stable hash of
 a string) or `node_id::from_u64`.
*>
typedef NodeId @constinit = ulong;

<* Get the raw u64 value (Rust: `NodeId::value`). *>
fn ulong NodeId.value(self) => (ulong)self;

<* The hash of the id for `HashMap` keys: the id is already a hash. *>
fn uint NodeId.hash(self) => (uint)(self ^ (self >> 32));

fn bool NodeId.equals(self, NodeId other) => self == other;

<* Derive the `Id` used internally for a node's egui state (layers, area_rect, etc) (Rust: `node::egui_id`). *>
fn Id egui_id(Id graph_id, NodeId node_id) => graph_id.with_int((ulong)node_id);

<*
 Describes the interaction state of a node (Rust: `NodeInteraction`).

 This is passed to the frame closure to allow styling based on selection state.
*>
struct NodeInteraction
{
	<* Whether the node is currently selected. *>
	bool selected;
	<* Whether the node is within the current selection rectangle. *>
	bool in_selection_rect;
	<* Whether or not the pointer is hovered over the node. *>
	bool hovered;
}

<*
 The default node widget (Rust: `Node`). Make one with `node::new(name)` or `node::from_id(id)`.

 A `Node` is a thin wrapper around a framed `Ui` and allows for instantiating arbitrary widgets internally.
*>
struct Node
{
	NodeId id;
	sz inputs_;
	sz outputs_;
	bool collapsed_;
	egui::Direction flow_;
	float socket_radius_;
	bool has_socket_color;
	Color32 socket_color_;
	bool has_max_width;
	float max_width_;
	float animation_time_;
	bool content_enabled_;
}

const float COLLAPSED_SOCKET_GAP_FACTOR @private = 0.25f;

<*
 The response returned by `NodeCtx.framed` and `NodeCtx.framed_with` (Rust: `FramedResponse<T>`).

 Carries the content's `InnerResponse` (whose `inner` is the content's `user`) alongside the `SocketLayout`
 describing socket positions for this node.
*>
struct FramedResponse
{
	InnerResponse inner;
	SocketLayout sockets;
}

<* The response returned by `Node.show_static` (Rust: `StaticNodeResponse<T>`). *>
struct StaticNodeResponse
{
	<* The framed content's response. *>
	InnerResponse inner;
	<* The hover response of each socket. *>
	SocketResponses sockets;
}

<* The kind of an `EdgeEvent`. *>
enum EdgeEventKind : char
{
	<* Occurs if a socket was just pressed to start creating an edge. *>
	STARTED,
	<* Occurs when the primary mouse button was released creating an edge ending at the specified socket. *>
	ENDED,
	<* If there was an edge in progress starting from this node, this indicates that it was cancelled. *>
	CANCELLED,
}

<* Events related to the creation of an edge to or from a node (Rust: `EdgeEvent`, an enum with data: `kind` and `index` are set for `STARTED` and `ENDED`). *>
struct EdgeEvent
{
	EdgeEventKind event;
	SocketKind kind;
	sz index;
}

fn bool EdgeEvent.equals(self, EdgeEvent other) @operator(==)
	=> self.event == other.event && (self.event == CANCELLED || (self.kind == other.kind && self.index == other.index));

<*
 An extension around the `Response` that indicates node selection (Rust: `NodeResponse<T>`, which derefs to the
 `egui::Response`; here use `response()`). The content's output is `inner()`: the `user` of the content closure, or
 null for a node culled by `show_or_cull` (Rust: `None`).
*>
struct NodeResponse
{
	InnerResponse response_;
	SocketResponses sockets_;
	bool selection_changed;
	bool selected_;
	bool removed_;
	bool has_edge_event;
	EdgeEvent edge_event_;
}

<* Whether or not the selection changed and, if so, whether or not the node is now selected (Rust: `NodeResponse::selection`); `NOT_FOUND` if it did not change. *>
fn bool? NodeResponse.selection(&self)
{
	if (!self.selection_changed) return NOT_FOUND~;
	return self.selected_;
}

<* Whether or not the node is selected (Rust: `NodeResponse::selected`). *>
fn bool NodeResponse.selected(&self) => self.selected_;

<*
 Whether or not the node was removed from the graph (Rust: `NodeResponse::removed`).

 This occurs if the `Delete` key is pressed while the node is selected.
*>
fn bool NodeResponse.removed(&self) => self.removed_;

<* The inner value returned by the node's content (Rust: `NodeResponse::inner`). *>
fn void* NodeResponse.inner(&self) => self.response_.inner;

<*
 Mutable access to the inner value returned by the node's content (Rust: `NodeResponse::inner_mut`). The inner value
 is the `void*` the content closure filled in, so this is a pointer to it: assign through it to replace the value
 that `inner()` and `into_inner()` return.
*>
fn void** NodeResponse.inner_mut(&self) => &self.response_.inner;

<* Produce the inner `InnerResponse` (Rust: `NodeResponse::into_inner`). *>
fn InnerResponse NodeResponse.into_inner(&self) => self.response_;

<* The node's `Response` (Rust: `Deref<Target = egui::Response>`). *>
fn Response* NodeResponse.response(&self) => &self.response_.response;

<* Whether or not any events occurred related to the creation of an edge (Rust: `NodeResponse::edge_event`); `NOT_FOUND` if none. *>
fn EdgeEvent? NodeResponse.edge_event(&self)
{
	if (!self.has_edge_event) return NOT_FOUND~;
	return self.edge_event_;
}

<* The collected `Response`s for each socket on this node (Rust: `NodeResponse::sockets`). *>
fn SocketResponses* NodeResponse.sockets(&self) => &self.sockets_;

<*
 Context passed to the node's content closure (Rust: `NodeCtx`).

 Provides access to interaction state and style, and ensures content is properly framed.
*>
struct NodeCtx
{
	Ui* ui;
	NodeInteraction interaction_;
	Vec2 min_size;
	Id graph_id_;
	NodeId node_id_;
	<* Whether the content widgets are enabled. False for a node with disabled content and for any node in an immutable graph. *>
	bool content_enabled;
	egui::Direction flow;
	sz inputs;
	sz outputs;
}

<* The content of a node (Rust: `impl FnOnce(NodeCtx<'_>) -> FramedResponse<R>`). It must call `framed` or `framed_with`. *>
alias NodeContentFn = fn FramedResponse(NodeCtx* ctx, void* user);

<* The content within a node's frame (Rust: `impl FnOnce(&mut egui::Ui, &mut SocketLayout) -> T`). *>
alias FramedFn = fn void(Ui* ui, SocketLayout* sockets, void* user);

<* The current interaction state of the node (Rust: `NodeCtx::interaction`). *>
fn NodeInteraction NodeCtx.interaction(&self) => self.interaction_;
<* The current egui style (Rust: `NodeCtx::style`). *>
fn Style* NodeCtx.style(&self) => &self.ui.style;
<* The ID of the graph with which this node is associated (Rust: `NodeCtx::graph_id`). *>
fn Id NodeCtx.graph_id(&self) => self.graph_id_;
<* The unique node ID for this node (i.e. it's index within the graph) (Rust: `NodeCtx::node_id`). *>
fn NodeId NodeCtx.node_id(&self) => self.node_id_;

<*
 The unique egui ID for this node (the graph ID combined with the node ID) (Rust: `NodeCtx::egui_id`).

 This is useful for creating persistent IDs for sub-components like Resize containers.
*>
fn Id NodeCtx.egui_id(&self) => egui_id(self.graph_id_, self.node_id_);

<*
 Show content with the default frame styling (Rust: `NodeCtx::framed`).

 Returns a `FramedResponse` containing the combined response and socket layout. The response:
 - Has a rect covering the entire framed area.
 - Reports interactions (clicks, drags, hovers) on any part of the node.
 - Is used by `Node.show` for selection and drag handling.

 The content closure receives a `SocketLayout*` which can be used to register explicit socket positions (e.g. via
 `SocketLayout.row`). If left unmodified, sockets are evenly spaced along the node edge.

 For custom frame styling, use `NodeCtx.framed_with`.
*>
fn FramedResponse NodeCtx.framed(&self, FramedFn content, void* user = null)
{
	Frame frame = default_frame(self.style(), self.interaction_);
	return self.framed_with(frame, content, user);
}

struct FramedCall @private
{
	NodeCtx* ctx;
	SocketLayout* layout;
	FramedFn content;
	void* user;
	InnerResponse scope;
}

<*
 Show content within a custom frame (Rust: `NodeCtx::framed_with`).

 Returns a `FramedResponse` containing the combined response and socket layout (see `framed`). For default frame
 styling, use `NodeCtx.framed`.
*>
fn FramedResponse NodeCtx.framed_with(&self, Frame frame, FramedFn content, void* user = null)
{
	SocketLayout socket_layout = socket_layout::evenly_spaced(self.flow, self.inputs, self.outputs, self.ui.ctx.frame_allocator());
	FramedCall call = { self, &socket_layout, content, user, {} };
	InnerResponse framed = frame.show(self.ui, fn void(Ui* ui, void* u) {
		FramedCall* c = u;
		UiBuilder builder = ui_builder::new().sense(egui::SENSE_CLICK_AND_DRAG);
		c.scope = ui.scope_builder(builder, fn void(Ui* ui, void* u) {
			FramedCall* c = u;
			ui.set_min_size(c.ctx.min_size);
			// Disable content widgets inside the frame, so that the frame itself keeps its normal styling.
			if (!c.ctx.content_enabled) ui.disable();
			c.content(ui, c.layout, c.user);
		}, c);
	}, &call);
	Response response = framed.response.union_(call.scope.response);
	return { { user, response }, socket_layout };
}

<* Optionally specify the max width of the `Node`'s frame (Rust: `Node::max_width`). By default, `ui.spacing().text_edit_width` is used. *>
fn Node Node.max_width(self, float w)
{
	self.has_max_width = true;
	self.max_width_ = w;
	return self;
}

<* The number of input sockets (Rust: `Node::inputs`). *>
fn Node Node.inputs(self, sz n)
{
	self.inputs_ = n;
	return self;
}

<* The number of output sockets (Rust: `Node::outputs`). *>
fn Node Node.outputs(self, sz n)
{
	self.outputs_ = n;
	return self;
}

<*
 Allow the node to shrink below the usual socket-spacing-driven minimum size when there are two or more sockets
 (Rust: `Node::collapsed`).

 Collapsed nodes still preserve a small amount of socket separation so multiple sockets do not fully overlap.
*>
fn Node Node.collapsed(self, bool collapsed)
{
	self.collapsed_ = collapsed;
	return self;
}

<*
 The direction of dataflow through the graph (Rust: `Node::flow`).

 This determines which edges the inputs and outputs are distributed across. E.g. `LEFT_TO_RIGHT` will have inputs on
 the left and outputs on the right. On vertical edges, inputs/outputs start at the top and end at the bottom. On
 horizontal edges, inputs/outputs start at the left and end at the right.

 Default direction is `LEFT_TO_RIGHT`.
*>
fn Node Node.flow(self, egui::Direction flow)
{
	self.flow_ = flow;
	return self;
}

<* The color of the input and output sockets (Rust: `Node::socket_color`). *>
fn Node Node.socket_color(self, Color32 color)
{
	self.has_socket_color = true;
	self.socket_color_ = color;
	return self;
}

<* The radius of the input and output sockets (Rust: `Node::socket_radius`). *>
fn Node Node.socket_radius(self, float radius)
{
	self.socket_radius_ = radius;
	return self;
}

<* The time taken (seconds) for the node to interpolate toward a new location (Rust: `Node::animation_time`). Default: `0.1`. *>
fn Node Node.animation_time(self, float time)
{
	self.animation_time_ = time;
	return self;
}

<*
 Whether the widgets inside the node are enabled (Rust: `Node::content_enabled`).

 A node with disabled content still drags, selects and connects edges, unlike a node in an immutable graph. Use this
 for a single node whose content must not be edited.

 Default: `true`.
*>
fn Node Node.content_enabled(self, bool enabled)
{
	self.content_enabled_ = enabled;
	return self;
}

<*
 Present the `Node` and add the given contents (Rust: `Node::show`).

 The content closure receives a `NodeCtx` which provides access to interaction state and ensures content is properly
 framed. Use `NodeCtx.framed` for default styling or `NodeCtx.framed_with` for custom frame styling:

 ```c3
 node::from_id(id).show(nctx, ui, fn FramedResponse(NodeCtx* c, void* user) {
 	return c.framed(fn void(Ui* ui, SocketLayout* s, void* user) { ui.label("Hello"); });
 });
 ```
*>
fn NodeResponse Node.show(&self, NodesCtx* ctx, Ui* ui, NodeContentFn content, void* user = null)
	=> self.show_impl(ctx, ui, content, user, false);

<*
 As `Node.show`, but `content` does not run while the node is out of view (Rust: `Node::show_or_cull`).

 The node is out of view when its frame, at its size from the last frame, lies outside the visible area of the graph,
 with a margin for the frame shadow and the socket highlights. Then the node keeps its last size and socket positions,
 so that edges, selection and the automatic layout still use them. Selection, removal and edge events occur as for a
 node in view. The response holds null (Rust: `None`) in place of the output of `content`, and has no socket
 responses.

 Use this in a large graph, where most nodes are out of view. Use `Node.show` for content that must run every frame,
 such as a widget that must keep keyboard focus while out of view.
*>
fn NodeResponse Node.show_or_cull(&self, NodesCtx* ctx, Ui* ui, NodeContentFn content, void* user = null)
	=> self.show_impl(ctx, ui, content, user, true);

struct StaticCall @private
{
	Node* node;
	Id graph_id;
	Vec2 content_min_size;
	NodeContentFn content;
	void* user;
	FramedResponse framed;
}

<*
 Show the node as a static widget at the ui cursor, outside any graph (Rust: `Node::show_static`).

 The frame and sockets paint exactly as within a `Graph`, but there is no layout, selection, dragging or edge
 interaction. `content` must call `NodeCtx.framed` or `NodeCtx.framed_with`, as within a graph. The socket responses
 sense hover only, for tooltips.
*>
fn StaticNodeResponse Node.show_static(&self, Ui* ui, NodeContentFn content, void* user = null)
{
	Vec2 min_size;
	Vec2 content_min_size;
	float socket_padding;
	self.min_sizes(ui, &min_size, &content_min_size, &socket_padding);
	float max_w = self.has_max_width ? self.max_width_ : ui.spacing().text_edit_width;
	Rect put_rect = rect::from_min_size(ui.cursor().min, { max_w, min_size.y });
	Id graph_id = ui.id;
	Id eid = egui_id(graph_id, self.id);
	LayerId socket_layer;
	LayerId frame_layer;
	sublayers(ui, eid, true, &socket_layer, &frame_layer);

	UiBuilder builder = ui_builder::new().max_rect(put_rect).layer_id(frame_layer);
	StaticCall call = { self, graph_id, content_min_size, content, user, {} };
	ui.scope_builder(builder, fn void(Ui* ui, void* u) {
		StaticCall* c = u;
		NodeCtx node_ctx = {
			.ui = ui,
			.min_size = c.content_min_size,
			.graph_id_ = c.graph_id,
			.node_id_ = c.node.id,
			.content_enabled = c.node.content_enabled_,
			.flow = c.node.flow_,
			.inputs = c.node.inputs_,
			.outputs = c.node.outputs_,
		};
		c.framed = c.content(&node_ctx, c.user);
	}, &call);
	Rect rect = call.framed.inner.response.rect;
	NodeSockets node_sockets = call.framed.sockets.resolve(self.flow_, rect, socket_padding, ui.ctx.frame_allocator());
	Color32 socket_color = self.has_socket_color ? self.socket_color_ : ui.visuals().text_color();
	SocketResponses sockets = paint_sockets(ui, eid, socket_layer, &node_sockets, socket_color, self.socket_radius_, null);
	return { call.framed.inner, sockets };
}

<* The minimum frame size that fits the sockets, the minimum content size within the frame's corner radius, and the socket padding. *>
fn void Node.min_sizes(&self, Ui* ui, Vec2* min_size_out, Vec2* content_min_size_out, float* socket_padding_out)
{
	// The frame should always be at least the interaction size.
	float min_item_spacing = math::min(ui.spacing().item_spacing.x, ui.spacing().item_spacing.y);
	float min_interact_len = math::min(ui.spacing().interact_size.x, ui.spacing().interact_size.y);
	Vec2 min_size = vec2::splat(min_interact_len);
	// However, it should also always be at least large enough to comfortably show all inlets/outlets.
	sz max_sockets = math::max(self.inputs_, self.outputs_);
	float min_socket_gap = min_interact_len + min_item_spacing;
	float win_corner_radius = (float)ui.visuals().window_corner_radius.ne;
	float padding = socket_padding(&ui.style);
	if (max_sockets > 1)
	{
		float factor = self.collapsed_ ? COLLAPSED_SOCKET_GAP_FACTOR : 1.0f;
		float min_len = (float)(max_sockets - 1) * min_socket_gap * factor + padding * 2.0f;
		if (self.flow_ == LEFT_TO_RIGHT || self.flow_ == RIGHT_TO_LEFT)
		{
			min_size.y = f32_max(min_size.y, min_len);
		}
		else
		{
			min_size.x = f32_max(min_size.x, min_len);
		}
	}
	// The content accounts for the frame corner radius.
	*min_size_out = min_size;
	*content_min_size_out = min_size - vec2::splat(win_corner_radius * 2.0f);
	*socket_padding_out = padding;
}

struct ShowCall @private
{
	Node* node;
	NodesCtx* ctx;
	bool culled;
	Vec2 culled_size;
	bool selected;
	bool in_selection_rect;
	Vec2 content_min_size;
	NodeContentFn content;
	void* user;
	FramedResponse framed;
}

<*
 Show the node with `content` (Rust: the private `Node::show_impl`).

 With `cull`, `content` does not run while the node is out of view, and the response holds null in place of the
 output of `content`.
*>
fn NodeResponse Node.show_impl(&self, NodesCtx* ctx, Ui* ui, NodeContentFn content, void* user, bool cull)
{
	// Indicate that we've visited this node this update.
	ctx.visited.add(self.id);

	// Determine the current position of the node relative to the graph origin.
	Pos2* target_pos_graph = ctx.layout.get_ref(self.id) ?? null;
	if (!target_pos_graph)
	{
		// If the mouse is over the graph, add the node under the mouse. Otherwise, add the node to the centre.
		Rect clip_rect = ui.clip_rect();
		Pos2 pos = clip_rect.center();
		if (ui.rect_contains_pointer(clip_rect))
		{
			if (try ptr = scene_response(ui).hover_pos()) pos = ptr;
		}
		// Snap the initial position so a freshly-spawned node is aligned on its very first frame (later frames are
		// snapped in `Graph.show`).
		if (ctx.has_snap) pos = snap_pos(ctx.snap, ctx.snap_step, pos);
		ctx.layout.set(self.id, pos);
		target_pos_graph = ctx.layout.get_ref(self.id)!!;
	}

	// Interpolate toward the desired position over time for auto-layout. Only do so if this node is not selected with
	// the primary mouse down.
	bool is_selected = is_node_selected(ui, ctx.graph_id, self.id);
	bool is_primary_down = ui.input().pointer.primary_down();
	float animation_time = is_selected && is_primary_down ? 0.0f : self.animation_time_;
	Pos2 pos_graph;
	{
		Id idx = ctx.graph_id.with_int((ulong)self.id).with("x");
		Id idy = ctx.graph_id.with_int((ulong)self.id).with("y");
		float x = ui.ctx.animate_value_with_time(idx, target_pos_graph.x, animation_time);
		float y = ui.ctx.animate_value_with_time(idy, target_pos_graph.y, animation_time);
		// With no animation time, egui resets the animation to the target but returns the value from before, which
		// would place the node a pass late.
		pos_graph = animation_time > 0.0f ? { x, y } : *target_pos_graph;
	}

	Vec2 min_size;
	Vec2 content_min_size;
	float socket_padding;
	self.min_sizes(ui, &min_size, &content_min_size, &socket_padding);
	float max_w = self.has_max_width ? self.max_width_ : ui.spacing().text_edit_width;
	Vec2 max_size = { max_w, ctx.graph_rect.height() };

	// Track changes in selection for the node response.
	bool selection_changed = false;

	// Determine whether or not this node is within the selection rect. If `shift` is down, rectangle selection is
	// reserved for edges. NOTE: We use the size from last frame as we don't know the size until the user's content is
	// added.
	GraphTempMemory* gmem = memory(ui.ctx, ctx.graph_id);
	bool has_last_size = gmem.node_sizes_.has_key(self.id);
	Vec2 last_size = gmem.node_sizes_.get(self.id) ?? vec2::ZERO;
	bool shift = ui.input().modifiers.shift;
	bool in_selection_rect = false;
	if (ctx.has_selection_rect && !shift)
	{
		in_selection_rect = ctx.selection_rect.intersects(rect::from_min_size(pos_graph, last_size));
	}
	// Update the selection if the primary mouse button was just released.
	if (ctx.select)
	{
		if (in_selection_rect && !shift)
		{
			selection_changed |= gmem.selection.nodes.add(self.id);
		}
		else if (!ui.input().modifiers.ctrl)
		{
			selection_changed |= set_remove(&gmem.selection.nodes, self.id);
		}
	}
	bool selected = gmem.selection.nodes.contains(self.id);

	// Custom framed node container that remains in the scene's layer.
	Rect put_rect = rect::from_min_size(pos_graph, { max_size.x, min_size.y });

	// A node out of view skips the work that only affects what is drawn.
	bool in_view = true;
	if (has_last_size)
	{
		Rect rect = rect::from_min_size(pos_graph, last_size);
		float margin = view_margin(&ui.style, self.socket_radius_);
		in_view = ui.clip_rect().intersects(rect.expand(margin));
	}
	bool culled = cull && has_last_size && !in_view;

	NodeId node_id = self.id;
	Id eid = egui_id(ctx.graph_id, node_id);
	LayerId socket_layer;
	LayerId frame_layer;
	sublayers(ui, eid, in_view, &socket_layer, &frame_layer);

	// A `Ui` scope for the node's layer.
	UiBuilder builder = ui_builder::new().max_rect(put_rect).layer_id(frame_layer).sense(egui::SENSE_CLICK_AND_DRAG);
	bool immutable = ctx.immutable;
	ShowCall call = { self, ctx, culled, last_size, selected, in_selection_rect, content_min_size, content, user, {} };
	InnerResponse inner_response = ui.scope_builder(builder, fn void(Ui* ui, void* u) {
		ShowCall* c = u;
		if (c.culled)
		{
			// Take the last size without the content, so that the node uses the same space and egui ids as in view.
			ui.set_min_size(c.culled_size);
			return;
		}
		bool hovered = ui.response().hovered();
		// Create the NodeCtx and call the user's content closure. The user is responsible for calling `framed` or
		// `framed_with` on the context.
		NodeCtx node_ctx = {
			.ui = ui,
			.interaction_ = { c.selected, c.in_selection_rect, hovered },
			.min_size = c.content_min_size,
			.graph_id_ = c.ctx.graph_id,
			.node_id_ = c.node.id,
			.content_enabled = c.node.content_enabled_ && !c.ctx.immutable,
			.flow = c.node.flow_,
			.inputs = c.node.inputs_,
			.outputs = c.node.outputs_,
		};
		c.framed = c.content(&node_ctx, c.user);
	}, &call);

	// Take the union of the ui scope and the frame response to monitor for interactions, and resolve the socket
	// layout to concrete positions.
	Response response;
	void* content_output;
	bool has_sockets = !culled;
	NodeSockets node_sockets;
	if (!culled)
	{
		response = inner_response.response.union_(call.framed.inner.response);
		node_sockets = call.framed.sockets.resolve(self.flow_, response.rect, socket_padding, ui.ctx.frame_allocator());
		content_output = call.framed.inner.inner;
	}
	else
	{
		response = inner_response.response;
		content_output = null;
	}

	// Update the stored data for this node and check for edge events.
	bool has_edge_event = false;
	EdgeEvent edge_event;
	{
		if (has_sockets)
		{
			// Snap the recorded size so auto-layout and selection see tidy values. Sizes always round (never floor)
			// so they can't shrink below the rendered frame and break hit-testing or packing.
			Vec2 size = ctx.has_snap ? snap_vec(ROUND, ctx.snap_step, response.rect.size()) : response.rect.size();
			gmem.node_sizes_.set(self.id, size);
			gmem.set_sockets(self.id, &node_sockets);
		}
		else
		{
			// A culled node keeps its size, and its sockets move with it.
			Vec2 delta = vec2::ZERO;
			if (try last_pos = gmem.node_positions.get(self.id)) delta = response.rect.min - last_pos;
			if (try sockets = gmem.sockets.get_ref(self.id)) sockets.translate(delta);
		}
		gmem.node_positions.set(self.id, response.rect.min);

		// Treat the pointer being over this node's frame as "over the graph" for next frame's socket detection while
		// an edge is in progress. `contains_pointer` stays true mid-drag (drag-and-drop target semantics) and is false
		// when a window fully occludes the frame.
		gmem.ptr_over_node |= response.contains_pointer();

		bool ctrl_down = ui.input().modifiers.ctrl;

		// If the frame is pressed, select the node.
		PointerState* pointer = &ui.input().pointer;
		if (response.is_pointer_button_down_on() && pointer.primary_pressed())
		{
			// If ctrl is down, check for deselection.
			bool was_selected = gmem.selection.nodes.contains(self.id);
			if (ctrl_down && was_selected)
			{
				selection_changed |= set_remove(&gmem.selection.nodes, self.id);
				selected = false;
			}
			else
			{
				// Clear other selections if ctrl is not pressed and this is newly pressed.
				if (!ctrl_down && !was_selected)
				{
					gmem.selection.changed |= !gmem.selection.nodes.is_empty();
					gmem.selection.nodes.clear();
				}
				selection_changed |= gmem.selection.nodes.add(self.id);
				selected = true;
				// Initialize drag - skip when immutable (still allow click-to-select above).
				if (!immutable && !gmem.has_pressed)
				{
					Pos2 ptr_graph = response.hover_pos() ?? pos2::ZERO;
					gmem.has_pressed = true;
					gmem.pressed = {
						.over_selection_at_origin = true,
						.origin_pos = ptr_graph,
						.current_pos = ptr_graph,
						.action = { .kind = DRAG_NODES, .has_node = true, .node = { self.id, pos_graph } },
					};
				}
			}
		}
		// If the primary button was pressed, check for edge events (skip when immutable).
		else if (!immutable && !response.is_pointer_button_down_on() && pointer.primary_pressed())
		{
			// If this node's socket was pressed, create a start event.
			if (gmem.has_pressed && gmem.pressed.action.kind == SOCKET && gmem.pressed.action.socket.node == self.id)
			{
				has_edge_event = true;
				edge_event = { STARTED, gmem.pressed.action.socket.kind, gmem.pressed.action.socket.index };
			}
			// Also check for deselection.
			bool over_selection = gmem.has_pressed && gmem.pressed.over_selection_at_origin;
			if (!ctrl_down && !over_selection && !gmem.selection.nodes.contains(self.id))
			{
				selection_changed |= set_remove(&gmem.selection.nodes, self.id);
				selected = false;
			}
		}
		// Check for edge creation / cancellation events (skip when immutable).
		else if (!immutable && ctx.has_socket_press_released)
		{
			Socket r = ctx.socket_press_released;
			if (gmem.has_closest_socket)
			{
				Socket c = gmem.closest_socket;
				if (r.kind == c.kind && self.id == r.node)
				{
					has_edge_event = true;
					edge_event = { .event = CANCELLED };
				}
				else if (self.id == c.node && ui.input().pointer.primary_released())
				{
					has_edge_event = true;
					edge_event = { ENDED, c.kind, c.index };
				}
			}
			else if (!has_edge_event && self.id == r.node)
			{
				has_edge_event = true;
				edge_event = { .event = CANCELLED };
			}
		}
	}

	// Paint and interact with all sockets of a node in view.
	SocketResponses socket_responses;
	if (has_sockets && in_view)
	{
		Color32 socket_color = self.has_socket_color ? self.socket_color_ : ui.visuals().text_color();
		socket_responses = show_sockets(ui, ctx.graph_id, self.id, eid, socket_layer, &node_sockets, socket_color, self.socket_radius_);
	}

	// If the delete or backspace key was pressed and the node is selected, remove it. Skip when immutable.
	bool removed = false;
	if (!immutable && selected && !ui.ctx.egui_wants_keyboard_input()
		&& (ui.input().key_pressed(DELETE) || ui.input().key_pressed(BACKSPACE)))
	{
		// Remove ourselves from the selection.
		selection_changed |= set_remove(&gmem.selection.nodes, self.id);
		selected = false;
		removed = true;
	}

	// Propagate this node's selection change to the graph-level dirty flag.
	if (selection_changed) gmem.selection.changed = true;
	if (selection_changed || removed || has_edge_event) response.mark_changed();

	return {
		.response_ = { content_output, response },
		.sockets_ = socket_responses,
		.selection_changed = selection_changed,
		.selected_ = selected,
		.removed_ = removed,
		.has_edge_event = has_edge_event,
		.edge_event_ = edge_event,
	};
}

<*
 Register the node's two sublayers of the ui's layer: the socket layer, which paints sockets above the ui's own
 content such as graph edges, and the frame layer above it. Both follow the ui layer's transform.

 Only a node in view registers its sublayers, as the cost for egui to register a sublayer grows with the number of
 layers. The sublayers of a node out of view still follow the transform, so that its widgets do not respond at an old
 position.
*>
fn void sublayers(Ui* ui, Id egui_id, bool in_view, LayerId* socket_layer, LayerId* frame_layer) @private
{
	LayerId parent = ui.layer_id();
	*socket_layer = { parent.order, egui_id.with("sockets") };
	*frame_layer = { parent.order, egui_id };
	LayerId[2] layers = { *socket_layer, *frame_layer };
	foreach (layer : layers)
	{
		if (in_view) ui.ctx.set_sublayer(parent, layer);
		if (try transform = ui.ctx.layer_transform_to_global(parent)) ui.ctx.set_transform_layer(layer, transform);
	}
}

<* How far out of the visible area of a graph a node still counts as in view, as its frame shadow and socket highlights paint outside its frame. *>
fn float view_margin(Style* style, float socket_radius) @private
{
	MarginF32 m = style.visuals.window_shadow.margin();
	float shadow = f32_max(f32_max(f32_max(m.left, m.right), m.top), m.bottom);
	return f32_max(shadow, highlight_radius(socket_radius));
}

<*
 The default frame styling used for the `Node`'s frame (Rust: `node::default_frame`).

 This applies selection styling based on the `NodeInteraction` state:
 - Selected nodes get the selection stroke.
 - Nodes in the selection rectangle get a dimmed selection stroke.
*>
fn Frame default_frame(Style* style, NodeInteraction interaction)
{
	Frame frame = frame::window(style);
	frame.shadow_.offset = { 2, 2 };
	frame.shadow_.spread = (char)((float)frame.shadow_.spread * 0.25f);
	// Style the frame based on interaction.
	frame.stroke_.width = style.visuals.selection.stroke.width;
	if (interaction.selected)
	{
		frame.stroke_ = style.visuals.selection.stroke;
	}
	else if (interaction.in_selection_rect)
	{
		Color32 color = style.visuals.weak_text_color();
		frame.shadow_.color = color;
		frame.stroke_ = style.visuals.selection.stroke;
		frame.stroke_.color = color;
	}
	return frame;
}

<* Constructors of `NodeId` (Rust: `impl NodeId`). *>
module egui_graph::node_id;
import egui_graph;

<*
 Create a new NodeId by hashing a string (Rust: `NodeId::new`).

 The id is the SipHash-1-3 hash of the value, with zero keys, fed the same bytes as Rust's `Hash` impl for `str`, so it
 equals the id the Rust crate makes from the same string. This hash does not change, so ids made from the same value
 can be saved and used again, e.g. as the keys of a saved `View` layout. Hash other values with a
 `siphash13::new()` hasher and `node_id::from_u64(hasher.finish())`.
*>
fn NodeId new(String id_src)
{
	SipHasher13 h = siphash13::new();
	h.write_str(id_src);
	return (NodeId)h.finish();
}

<* Create a NodeId directly from a u64 (Rust: `NodeId::from_u64`, also `From<u64>`). *>
fn NodeId from_u64(ulong v) => (NodeId)v;

<* Constructors of `Node` (Rust: `impl Node`). *>
module egui_graph::node;
import egui_graph, egui;

<* Begin instantiating a new node widget (Rust: `Node::new`), its id hashed from `id_src` with `node_id::new`. *>
fn Node new(String id_src) => from_id(node_id::new(id_src));

<* Construct the node directly from its `NodeId` (Rust: `Node::from_id`). *>
fn Node from_id(NodeId id)
{
	return {
		.id = id,
		.flow_ = LEFT_TO_RIGHT,
		.socket_radius_ = 3.0f,
		.animation_time_ = 0.1f,
		.content_enabled_ = true,
	};
}
