<*
 egui_graph: a general-purpose node graph widget for egui (a native C3 port of the Rust crate
 [egui_graph](https://crates.io/crates/egui_graph) 0.19.1, nannou-org/egui_graph).

 Build a `Graph` with `graph::new("name")`, keep a `View` (the visible scene rect and the `Layout`, the position of
 each node) between frames, and call `Graph.show(&view, ui, content, user)`. Inside `content`, `Show.nodes` shows the
 nodes (`Node.show` with a framed content closure) and `Show.edges` the edges (`Edge.show`). Nodes are dragged with
 the primary button, selected by clicking or with a selection rectangle on the background, and deleted with
 `Delete` / `Backspace`; edges are made by dragging from a socket to another socket (see `NodeResponse.edge_event`);
 the view pans with the middle button or the scroll wheel and zooms with ctrl + scroll. `layout` / `layout_routed`
 compute an automatic socket-aware layered layout, `route_edges` routes edges around nodes, and `align_nodes` /
 snapping tidy positions.

 C3 shape of the port:
 - One module, `egui_graph`, for the crate root and its public modules (`bezier`, `edge`, `layout`, `node`, `socket`;
   `paint` is the sub-module `egui_graph::paint`). Constructors live in sub-modules named after the types:
   `graph::new`, `node::new` / `node::from_id`, `node_id::new` / `node_id::from_u64`, `edge::new`,
   `edge_shape::bezier`, `cubic::from_edge_points`, `path::curve_via`, `layout_node::new`, `layout_params::new`,
   `socket_layout::evenly_spaced`, `auto_pan::DEFAULT`, `align_targets::DEFAULT`, `siphash13::new`.
 - Closures are `fn` pointers with a trailing `void* user`; the `inner` of every response is that `user` (Rust's `R`).
 - `Option<T>` builder arguments become a setter plus a `no_x()` disabler (`Graph.snap` / `no_snap`,
   `Graph.auto_pan` / `no_auto_pan`) and `Option<usize>` socket indices take `NO_SOCKET`; `Option<T>` results are
   optionals that fail with `NOT_FOUND`.
 - Tuples become small structs: `PosNormal` (`(Pos2, Vec2)`), `EdgeKey` (`((NodeId, OutputIx), (NodeId, InputIx))`),
   `LayoutEntry`, `PlacedNode`, `NodeSize`, `NodePair`, `RoutedLayout`.
 - Enums with data become tagged structs: `EdgeShape` (`kind`), `EdgeEvent` (`event`).
 - The graph's temporary memory (`GraphTempMemory`, an `Arc<Mutex<_>>` in Rust) is owned by egui's `IdTypeMap` under
   the graph id; `graph_memory(ctx, id)` / `with_graph_memory` reach it.
 - Per-frame results (selection lists, socket responses, paths) are allocated with the frame allocator.
 - The `serde` feature is not ported (save a `Layout` yourself; `NodeId`s are stable).

 ## License

 egui_graph is distributed under the MIT license (see `LICENSE-MIT` in this folder):

 Copyright (c) 2023 MindBuffer

 Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
 documentation files (the "Software"), to deal in the Software without restriction, including without limitation the
 rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to
 permit persons to whom the Software is furnished to do so, subject to the following conditions:

 The above copyright notice and this permission notice shall be included in all copies or substantial portions of the
 Software.

 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
 WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
 COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
 OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
*>
module egui_graph;
import emath, ecolor, epaint, egui, std::math @norecurse, std::collections::map, std::collections::set, std::collections::list, std::sort;

<* The location of the top-left of each node relative to the centre of the graph area (Rust: `Layout`). *>
alias Layout = HashMap{NodeId, Pos2};
<* The recorded size of each node (Rust: the private `NodeSizes`). *>
alias NodeSizes = HashMap{NodeId, Vec2};
<* A set of nodes (Rust: `HashSet<NodeId>`). *>
alias NodeIdSet = HashSet{NodeId};
alias NodePositions = HashMap{NodeId, Pos2};
alias SocketsMap = HashMap{NodeId, NodeSockets};

<* Remove `v` from `set`, returning whether it was there (Rust: `HashSet::remove`). *>
fn bool set_remove(NodeIdSet* set, NodeId v) @private
{
	if (!set.contains(v)) return false;
	set.remove(v);
	return true;
}

<* The main interface for the `Graph` widget (Rust: `Graph`). Make one with `graph::new(name)` or `graph::from_id(id)`. *>
struct Graph
{
	bool background_;
	bool dot_grid_;
	<* The base spacing of the dot grid in graph-space units, or none to derive it from the style's interaction size. *>
	bool has_dot_grid_step;
	float dot_grid_step_;
	Rangef zoom_range_;
	bool has_max_inner_size;
	Vec2 max_inner_size_;
	bool center_view_;
	<* How the view responds when the available viewport size changes. *>
	ResizeBehavior resize_behavior_;
	<* How the view pans while a drag holds the pointer near the edge of the graph area, unless `has_auto_pan` is false. *>
	bool has_auto_pan;
	AutoPan auto_pan_;
	Id id;
	<* If set, overwrite the graph's selected nodes at the start of the frame (borrowed). *>
	bool has_selected_nodes;
	NodeId[] selected_nodes_;
	<*
	 When `true`, prevents structural changes while preserving navigation and selection.

	 Unlike `Ui.disable()` which disables all interaction (including panning, zooming, and selection), `immutable`
	 only prevents structural changes - node positions, edges, and node content remain view-only while navigation and
	 selection continue to work.
	*>
	bool immutable_;
	<* How node positions and frame sizes are snapped to whole graph-space units, unless `has_snap` is false. *>
	bool has_snap;
	Snap snap_;
	<* The granularity (in graph-space units) used when snapping. *>
	float snap_step_;
	<* Whether dragged nodes snap to align their edges, centers or sockets with other nodes. *>
	bool align_;
	<* Which node features are considered when aligning. *>
	AlignTargets align_targets_;
	<* The screen-pixel distance within which an alignment snaps, or none to derive it from the style's `interact_radius`. *>
	bool has_align_threshold;
	float align_threshold_;
	<* A held modifier that temporarily disables alignment during a drag. *>
	Modifiers align_disable_modifier_;
	<* Whether to draw a subtle guide line along an edge/center that is currently aligning during a drag. *>
	bool align_guides_;
	<* The stroke for alignment guide lines (width in screen pixels), or none to derive a subtle default from the style. *>
	bool has_align_guide_stroke;
	Stroke align_guide_stroke_;
}

<* How the view responds when the available viewport size changes (e.g. a pane or window resize) (Rust: `ResizeBehavior`). *>
enum ResizeBehavior : char
{
	<* Preserve the zoom level (pixels-per-world-unit), revealing more or less of the scene as the viewport grows or shrinks. This is the default. *>
	MAINTAIN_ZOOM,
	<*
	 Preserve the visible region of the scene, letting egui's `Scene` refit it into the new viewport size. This
	 changes the apparent zoom and matches the behaviour prior to `MAINTAIN_ZOOM`.
	*>
	MAINTAIN_VIEW,
}

<*
 How the view pans while a drag holds the pointer near the edge of the graph area. See `Graph.auto_pan` (Rust:
 `AutoPan`).

 On each axis, the pan speed grows linearly from zero at `margin` pixels inside an edge to `max_speed` at the edge and
 beyond.
*>
struct AutoPan
{
	<* The width of the band along each edge of the graph area within which the view pans, in screen pixels. *>
	float margin;
	<* The pan speed with the pointer at or past an edge, in screen pixels per second. *>
	float max_speed;
}

<*
 How node positions and frame sizes are snapped to whole graph-space units (Rust: `Snap`).

 Snapping happens in graph space (egui's `Scene` applies zoom/pan separately), keeping saved layouts tidy and nodes
 easy to align. "Off" is `Graph.no_snap()` (Rust: `Option<Snap>::None`).
*>
enum Snap : char
{
	<* Round to the nearest multiple of the step. This is the default. *>
	ROUND,
	<* Round down (toward negative infinity) to a multiple of the step. *>
	FLOOR,
}

<*
 Which node features are considered when snap-aligning a dragged selection to other nodes. See `Graph.align` and
 `Graph.align_targets` (Rust: `AlignTargets`).
*>
struct AlignTargets
{
	<* Align the left/right/top/bottom edges. *>
	bool edges;
	<* Align the horizontal and vertical centers. *>
	bool centers;
	<*
	 Align an output socket with an input socket downstream of it, across the flow, so the edge between them runs
	 straight. Only nodes of the same flow direction align their sockets.
	*>
	bool sockets;
}

<* The line a selection of nodes is aligned into by `align_nodes` (Rust: `Alignment`). *>
enum Alignment : char
{
	<* Nodes share an x coordinate, forming a vertical column. *>
	COLUMN,
	<* Nodes share a y coordinate, forming a horizontal row. *>
	ROW,
}

<*
 Which feature of each node `align_nodes` unifies onto the common line (Rust: `AlignBy`).

 For a `COLUMN` this selects the left edges / centers / right edges; for a `ROW`, the top edges / centers / bottom
 edges.
*>
enum AlignBy : char
{
	<* Align the top-left corners (the stored positions). Ignores node sizes. This is the default. *>
	MIN,
	<* Align the node centers. *>
	CENTER,
	<* Align the bottom-right corners. *>
	MAX,
}

<* The selected nodes (Rust: the private `Selection`). *>
struct Selection
{
	<* The set of currently selected nodes. *>
	NodeIdSet nodes;
	<* Whether the selection was modified this frame. *>
	bool changed;
}

<* What a press of the primary button does (Rust: the private `PressAction`). *>
enum PressActionKind : char
{
	<* A node was pressed and a drag is taking place. *>
	DRAG_NODES,
	<* The graph was pressed and we are performing a selection. *>
	SELECT,
	<* A node's socket was pressed in order to start creating a connection. *>
	SOCKET,
}

<* The node pressed to start a drag (Rust: the private `PressedNode`). *>
struct PressedNode
{
	<* Unique Id of the node. *>
	NodeId id;
	<* The position of the node over the graph at the origin of the press. *>
	Pos2 position_at_origin;
}

<* The action of a press (Rust: the private `PressAction` enum with data). *>
struct PressAction
{
	PressActionKind kind;
	<* For `DRAG_NODES`: the node that was pressed to initiate the drag, once it is known. *>
	bool has_node;
	PressedNode node;
	<* For `SOCKET`: the pressed socket. *>
	Socket socket;
}

<* State related to the last press of the primary pointer button over the graph (Rust: the private `Pressed`). *>
struct Pressed
{
	<* Whether or not the pointer is currently over one of the selected nodes. *>
	bool over_selection_at_origin;
	<* The origin of the pointer over the graph at the begining of the press. *>
	Pos2 origin_pos;
	<* The current position over the graph. *>
	Pos2 current_pos;
	<* The action performed by this press. *>
	PressAction action;
}

<*
 State related to the graph UI (Rust: `GraphTempMemory`, kept in an `Arc<Mutex<_>>` in egui's temp data).

 Owned by egui's `IdTypeMap` under the graph id and freed with it; reach it with `graph_memory` or
 `with_graph_memory`.
*>
struct GraphTempMemory
{
	Allocator allocator;
	<* The most recently recorded size of each node. Primarily used to check for node selection, as we don't know the size of the node until the contents have been instantiated. *>
	NodeSizes node_sizes_;
	<* The position of each node when its size was recorded. Used to move the recorded sockets of a node that moves while out of view, as it does not resolve its sockets again. *>
	NodePositions node_positions;
	<* The currently selected nodes and edges. *>
	Selection selection;
	<* Whether or not the primary button was pressed on the graph area and is still down. Used for tracking selection and dragging. *>
	bool has_pressed;
	Pressed pressed;
	<* The layout of each node's sockets, collected during node instantiation. Used to provide the position and normal of each socket when instantiating edges. *>
	SocketsMap sockets;
	<* The closest socket that the pointer can press or connect to. Over a node frame, this is set only while an edge is in progress, as a press there drags the node. Never set when the graph is immutable. *>
	bool has_closest_socket;
	Socket closest_socket;
	<* Whether the pointer was over any node frame during the previous frame. *>
	bool ptr_over_node;
	<* The most recently observed available viewport size. Used to preserve the zoom level across viewport resizes. *>
	bool has_last_viewport_size;
	Vec2 last_viewport_size;
}

fn void GraphTempMemory.init(&self, Allocator allocator)
{
	self.allocator = allocator;
	self.node_sizes_.init(allocator);
	self.node_positions.init(allocator);
	self.selection.nodes.init(allocator);
	self.sockets.init(allocator);
}

<* Release the memory (called by egui when the graph's temp data is dropped). *>
fn void GraphTempMemory.free(&self)
{
	if (!self.allocator) return;
	self.sockets.@each(; NodeId id, NodeSockets s)
	{
		s.free(self.allocator);
	};
	self.sockets.free();
	self.node_sizes_.free();
	self.node_positions.free();
	self.selection.nodes.free();
	*self = {};
}

<* Get the recorded sizes of all nodes (Rust: `GraphTempMemory::node_sizes`). *>
fn NodeSizes* GraphTempMemory.node_sizes(&self) => &self.node_sizes_;

<*
 The most recently resolved socket positions for each node (Rust: `GraphTempMemory::node_sockets`).

 Useful for deriving exact node-relative socket offsets (e.g. for `LayoutNode.input_offsets`) when nodes position
 their sockets explicitly.
*>
fn SocketsMap* GraphTempMemory.node_sockets(&self) => &self.sockets;

fn void GraphTempMemory.set_sockets(&self, NodeId id, NodeSockets* sockets)
{
	if (try old = self.sockets.get(id)) old.free(self.allocator);
	self.sockets.set(id, sockets.copy(self.allocator));
}

<*
 Configuration for the graph (Rust: `View`): the visible area of the graph's `Scene` and the layout of the nodes.

 A zeroed `View` is the default (Rust: `View::default()`); its layout initialises itself on first use with the
 temp allocator, so `init` it with a lasting allocator to keep it across frames, and `free` it when done.
*>
struct View
{
	<* The visible area of the graph's `Scene`. *>
	Rect scene_rect;
	Layout layout;
}

<* Start an empty view whose layout is allocated with `allocator`. *>
fn void View.init(&self, Allocator allocator)
{
	self.scene_rect = rect::ZERO;
	self.layout.init(allocator);
}

<* Release the layout. *>
fn void View.free(&self) => self.layout.free();

<*
 The context returned by the `Graph` widget. Allows for setting nodes and edges (Rust: `Show`). Valid until
 `Graph.show` returns.
*>
struct Show
{
	<* Useful for accessing the `GraphTempMemory`. *>
	Id graph_id;
	<* The full area covered by the `Graph` within the UI. *>
	Rect graph_rect;
	<* If a selection is being performed with the pointer, this is the covered area. *>
	bool has_selection_rect;
	Rect selection_rect;
	<* Whether or not the primary mouse button was just released to perform the selection. *>
	bool select;
	<* The closest socket that the pointer can press or connect to. *>
	bool has_closest_socket;
	Socket closest_socket;
	<* Whether or not the primary mouse button was just released to end edge creation. *>
	bool has_socket_press_released;
	Socket socket_press_released;
	<* Track all nodes that were visited this update. We will use this to remove old node state. *>
	NodeIdSet* visited;
	Layout* layout;
	<* Whether the graph is in immutable (view-only) mode. *>
	bool immutable;
	<* How frame sizes are snapped, unless `has_snap` is false. *>
	bool has_snap;
	Snap snap;
	<* The granularity (in graph-space units) used when snapping. *>
	float snap_step;
}

<* A context to assist with the instantiation of node widgets (Rust: `NodesCtx`). *>
struct NodesCtx
{
	Id graph_id;
	Rect graph_rect;
	bool has_selection_rect;
	Rect selection_rect;
	bool select;
	bool has_socket_press_released;
	Socket socket_press_released;
	NodeIdSet* visited;
	Layout* layout;
	<* Whether the graph is in immutable (view-only) mode. *>
	bool immutable;
	<* How frame sizes are snapped, unless `has_snap` is false. *>
	bool has_snap;
	Snap snap;
	<* The granularity (in graph-space units) used when snapping. *>
	float snap_step;
}

<* A context to assist with the instantiation of edge widgets (Rust: `EdgesCtx`). *>
struct EdgesCtx
{
	Id graph_id;
	Rect graph_rect_;
	bool has_selection_rect;
	Rect selection_rect;
	bool has_closest_socket;
	Socket closest_socket;
	<* Whether an edge is in progress. Found once for all edges of the frame. *>
	bool edge_in_progress;
	<* The graph's temporary memory. Fetched once for all edges of the frame. *>
	GraphTempMemory* memory;
	<* Whether the graph is in immutable (view-only) mode. *>
	bool immutable;
}

<* The set of detected graph interaction for a single graph widget update prior to node interaction. *>
struct GraphInteraction @private
{
	bool has_pressed;
	Pressed pressed;
	bool has_socket_press_released;
	Socket socket_press_released;
	bool select;
	bool has_selection_rect;
	Rect selection_rect;
	Vec2 drag_nodes_delta;
	<* The pressed node of a node drag that ended this update. *>
	bool has_drag_released;
	PressedNode drag_released;
}

<* The response returned by `Graph.show` (Rust: `GraphResponse<R>`). *>
struct GraphResponse
{
	<* The user's value: the `user` passed to `Graph.show`. *>
	void* inner;
	<* The egui `Response` for the graph's scene area. *>
	Response response;
	<* Whether the selection changed this frame (Rust: `selection_changed.is_some()`). *>
	bool has_selection_changed;
	<* The set of selected nodes, sorted, when the selection changed this frame (frame allocated). *>
	NodeId[] selection_changed;
	<*
	 Whether a drag of the selected nodes ended this frame with the nodes in a new position.

	 This is `true` only on the frame the drag ends. A press and release in place, or a drag back to the start, leaves
	 it `false`. Use it to tell a move by the user from layout changes the graph makes itself, such as snapping or
	 placing a node that has no position.
	*>
	bool nodes_moved;
}

<* The edge the user is in the progress of creating (Rust: `EdgeInProgress`). *>
struct EdgeInProgress
{
	<* The socket at the start end of the edge. *>
	PositionedSocket start;
	<*
	 The end position of the edge in progress.

	 If there is no socket within the interaction radius, this will be the pointer position. Otherwise, this will be
	 the position of the closest socket who's `SocketKind` is opposite to `start.kind`.
	*>
	Pos2 end_pos;
	<* Whether a socket of the opposite kind is within the interaction radius (Rust: `end_socket.is_some()`). *>
	bool has_end_socket;
	<* The kind of the closest socket who's `SocketKind` is opposite to `start.kind`. *>
	SocketKind end_socket_kind;
	<* The normal of that socket. *>
	Vec2 end_socket_normal;
}

<* The content of a graph (Rust: `impl FnOnce(&mut egui::Ui, Show) -> R`). *>
alias GraphFn = fn void(Ui* ui, Show* show, void* user);
<* The content of `Show.nodes` (Rust: `impl FnOnce(&mut NodesCtx, &mut egui::Ui)`). *>
alias NodesFn = fn void(NodesCtx* ctx, Ui* ui, void* user);
<* The content of `Show.edges` (Rust: `impl FnOnce(&mut EdgesCtx, &mut egui::Ui)`). *>
alias EdgesFn = fn void(EdgesCtx* ctx, Ui* ui, void* user);
<* Reads the graph memory (Rust: `impl FnOnce(&GraphTempMemory) -> R`). *>
alias GraphMemoryFn = fn void(GraphTempMemory* gmem, void* user);

// --- Graph builder ------------------------------------------------------------------------------------------------

<* Whether or not to fill the background (Rust: `Graph::background`). Default is `true`. *>
fn Graph Graph.background(self, bool show)
{
	self.background_ = show;
	return self;
}

<* Whether or not to show the dot grid (Rust: `Graph::dot_grid`). Default is `true`. *>
fn Graph Graph.dot_grid(self, bool show)
{
	self.dot_grid_ = show;
	return self;
}

<*
 The base spacing of the dot grid, in graph-space units (Rust: `Graph::dot_grid_step`).

 The grid is anchored at the origin `(0, 0)` and coarsens in power-of-two multiples when zoomed far out (to bound the
 dots painted per frame). Both the dot grid and `snap` are anchored at the origin, so setting this equal to (or an
 integer multiple of) `snap_step` makes snapped nodes land on the grid. The two remain independent - neither is
 derived from the other.

 Default: none, deriving the spacing from the style's interaction size.
*>
fn Graph Graph.dot_grid_step(self, float step)
{
	self.has_dot_grid_step = true;
	self.dot_grid_step_ = step;
	return self;
}

<* Set the allowed zoom range (Rust: `Graph::zoom_range`). A zoom < 1.0 zooms out, while a zoom > 1.0 zooms in. Default: `graph::DEFAULT_ZOOM_RANGE`. *>
fn Graph Graph.zoom_range(self, Rangef zoom_range)
{
	self.zoom_range_ = zoom_range;
	return self;
}

<* Set the maximum size of the scene's inner `Ui` that will be created (Rust: `Graph::max_inner_size`). *>
fn Graph Graph.max_inner_size(self, Vec2 max_inner_size)
{
	self.has_max_inner_size = true;
	self.max_inner_size_ = max_inner_size;
	return self;
}

<* Whether or not to center the view around the content of the graph (Rust: `Graph::center_view`). Default: `graph::DEFAULT_CENTER_VIEW`. *>
fn Graph Graph.center_view(self, bool center_view)
{
	self.center_view_ = center_view;
	return self;
}

<* How the view responds when the available viewport size changes (e.g. a pane or window resize) (Rust: `Graph::resize_behavior`). Default: `graph::DEFAULT_RESIZE_BEHAVIOR`. *>
fn Graph Graph.resize_behavior(self, ResizeBehavior behavior)
{
	self.resize_behavior_ = behavior;
	return self;
}

<*
 How the view pans while a drag holds the pointer near the edge of the graph area (Rust: `Graph::auto_pan(Some(..))`;
 `no_auto_pan` disables it).

 This lets a node drag, an edge in progress or a rectangle selection reach parts of the graph outside the view. In an
 immutable graph, only a rectangle selection pans the view. The view pans only once a press becomes a drag, so a
 click near the edge does not move it. Has no effect while `center_view` is set.

 Default: `auto_pan::DEFAULT`.
*>
fn Graph Graph.auto_pan(self, AutoPan auto_pan)
{
	self.has_auto_pan = true;
	self.auto_pan_ = auto_pan;
	return self;
}

<* Disable auto-pan (Rust: `Graph::auto_pan(None)`). *>
fn Graph Graph.no_auto_pan(self)
{
	self.has_auto_pan = false;
	return self;
}

<*
 Set the selected nodes for this frame (Rust: `Graph::selected_nodes`).

 This overwrites the current selection in the graph's temporary memory at the start of the next `show` call. The
 slice is borrowed until then.
*>
fn Graph Graph.selected_nodes(self, NodeId[] nodes)
{
	self.has_selected_nodes = true;
	self.selected_nodes_ = nodes;
	return self;
}

<*
 Set immutable (view-only) mode (Rust: `Graph::immutable`).

 When `true`, prevents structural changes while preserving navigation and selection. Node dragging, edge
 creation/deletion, node deletion, and node content widgets are all disabled.

 Default: `false`.
*>
fn Graph Graph.immutable(self, bool immutable)
{
	self.immutable_ = immutable;
	return self;
}

<*
 How node positions and frame sizes are snapped to whole graph-space units (Rust: `Graph::snap(Some(..))`; `no_snap`
 disables snapping entirely).

 Snapping keeps saved layouts tidy, makes nodes easier to align, and avoids sub-pixel rendering at pixel-perfect
 zoom. Positions honour the chosen mode; recorded frame sizes always round to nearest (never floor) so they can't
 shrink below the rendered frame.

 Default: `graph::DEFAULT_SNAP` (`ROUND`).
*>
fn Graph Graph.snap(self, Snap snap)
{
	self.has_snap = true;
	self.snap_ = snap;
	return self;
}

<* Disable snapping (Rust: `Graph::snap(None)`). *>
fn Graph Graph.no_snap(self)
{
	self.has_snap = false;
	return self;
}

<*
 The granularity (in graph-space units) used when snapping (Rust: `Graph::snap_step`).

 Values `<= 0` (or non-finite) disable snapping for that value. Use a coarser step (e.g. `8.0`) to align nodes to a
 visible grid.

 Default: `graph::DEFAULT_SNAP_STEP` (`1.0`).
*>
fn Graph Graph.snap_step(self, float step)
{
	self.snap_step_ = step;
	return self;
}

<*
 Whether dragged nodes snap to align their edges, centers or sockets with other nodes (Rust: `Graph::align`).

 When a dragged node (or selection) comes within `align_threshold` of another node, it snaps along that axis so the
 features in `align_targets` line up. Each axis is decided independently and takes priority over `snap`: an axis that
 finds an alignment uses it, while an axis that doesn't falls back to the snap setting. Hold `align_disable_modifier`
 to suppress it.

 Default: `graph::DEFAULT_ALIGN` (`true`).
*>
fn Graph Graph.align(self, bool align)
{
	self.align_ = align;
	return self;
}

<* Which node features (`AlignTargets`) are considered when aligning (Rust: `Graph::align_targets`). Default: `graph::DEFAULT_ALIGN_TARGETS` (edges and sockets). *>
fn Graph Graph.align_targets(self, AlignTargets targets)
{
	self.align_targets_ = targets;
	return self;
}

<*
 The distance (in *screen* pixels) within which an edge, center or socket snaps to align (Rust:
 `Graph::align_threshold`).

 The value is converted to graph units using the live zoom each frame, so the snap "feel" stays constant in pixels
 across zoom levels. When unset (the default), the threshold is derived from the style's `interact_radius`.
*>
fn Graph Graph.align_threshold(self, float threshold)
{
	self.has_align_threshold = true;
	self.align_threshold_ = threshold;
	return self;
}

<*
 The keyboard modifier held to temporarily disable alignment during a drag (the axis then falls back to the `snap`
 setting) (Rust: `Graph::align_disable_modifier`).

 Default: `graph::DEFAULT_ALIGN_DISABLE_MODIFIER` (`modifiers::ALT`).
*>
fn Graph Graph.align_disable_modifier(self, Modifiers modifier)
{
	self.align_disable_modifier_ = modifier;
	return self;
}

<* Whether to draw a subtle guide line along an edge/center that is currently aligning during a drag (Rust: `Graph::align_guides`). Default: `true`. *>
fn Graph Graph.align_guides(self, bool guides)
{
	self.align_guides_ = guides;
	return self;
}

<*
 The stroke used for alignment guide lines (Rust: `Graph::align_guide_stroke`).

 The width is interpreted in *screen* pixels (converted to graph units via the live zoom, so it stays a constant
 on-screen thickness). When unset (the default), a subtle stroke is derived from the style's selection colour.
*>
fn Graph Graph.align_guide_stroke(self, Stroke stroke)
{
	self.has_align_guide_stroke = true;
	self.align_guide_stroke_ = stroke;
	return self;
}

<* What the scene closure of `Graph.show` needs and returns. *>
struct SceneCall @private
{
	Graph* graph;
	Layout* layout;
	Rect graph_rect;
	GraphFn content;
	void* user;
	bool nodes_moved;
	bool has_selection_changed;
	NodeId[] selection_changed;
	Rect bounding_rect;
}

<* An alignment guide collected during a drag: `(is_x_axis, line)`. *>
struct GuideLine @private
{
	bool is_x_axis;
	AlignLine line;
}

<*
 The response of the scene's `Ui` inside the content of a graph (Rust: `ui.response()` of the scene ui, which senses
 clicks and drags on the whole background). Falls back to `ui.response()` for any other `Ui`.
*>
fn Response scene_response(Ui* ui)
{
	if (try r = ui.ctx.read_response(ui.id.with("__pan"))) return r;
	return ui.response();
}

<*
 Begin showing the Graph (Rust: `Graph::show`).

 Returns a `GraphResponse` containing the user's value (`user`), the scene `Response`, and the current set of
 selected nodes.
*>
fn GraphResponse Graph.show(&self, View* view, Ui* ui, GraphFn content, void* user = null)
{
	// The full area to be occuppied by the graph.
	Rect graph_rect = ui.available_rect_before_wrap();
	Rect* scene_rect = &view.scene_rect;

	// Preserve the zoom level across viewport resizes (see `MAINTAIN_ZOOM`). egui's `Scene` treats `scene_rect` as
	// the visible region and refits it into the available size every frame, so without this a resize changes the
	// apparent zoom. We rescale `scene_rect` so the next fit reproduces the previous scale.
	Vec2 viewport_size = graph_rect.size();
	{
		GraphTempMemory* gmem = memory(ui.ctx, self.id);
		// Skip when `center_view` is set: `scene_rect` is overwritten after the scene is shown.
		if (self.resize_behavior_ == MAINTAIN_ZOOM && !self.center_view_ && gmem.has_last_viewport_size)
		{
			*scene_rect = maintain_zoom_scene_rect(*scene_rect, gmem.last_viewport_size, viewport_size, self.zoom_range_);
		}
		// Record unconditionally so toggling `center_view`/behaviour works.
		gmem.has_last_viewport_size = true;
		gmem.last_viewport_size = viewport_size;

		// Pan the view while a drag holds the pointer near the edge of the graph area. As this happens before the
		// scene shows, the graph-space pointer of this frame includes the pan, so dragged nodes, an edge in progress
		// and a selection rect follow the pointer. Skip when `center_view` is set, as above.
		if (self.has_auto_pan && !self.center_view_)
		{
			PressAction* action = gmem.has_pressed ? &gmem.pressed.action : null;
			Vec2 velocity = drag_pan_velocity(ui, self.auto_pan_, graph_rect, action, self.immutable_);
			if (velocity != vec2::ZERO)
			{
				Vec2 delta = velocity * ui.input().stable_dt;
				*scene_rect = pan_scene_rect(*scene_rect, viewport_size, self.zoom_range_, delta);
				ui.ctx.request_repaint();
			}
		}
	}

	// Create the Scene.
	Scene scene = scene::new().zoom_range(self.zoom_range_).drag_pan_buttons(drag_pan_buttons::MIDDLE);
	if (self.has_max_inner_size) scene = scene.max_inner_size(self.max_inner_size_);

	SceneCall call = { .graph = self, .layout = &view.layout, .graph_rect = graph_rect, .content = content, .user = user };
	InnerResponse scene_ir = scene.show(ui, scene_rect, fn void(Ui* ui, void* u) {
		SceneCall* c = u;
		c.graph.show_scene(ui, c);
	}, &call);

	if (self.center_view_)
	{
		Rect rect = call.bounding_rect;
		view.scene_rect = rect.expand(rect.width() * 0.1f);
	}

	return {
		.inner = user,
		.response = scene_ir.response,
		.has_selection_changed = call.has_selection_changed,
		.selection_changed = call.selection_changed,
		.nodes_moved = call.nodes_moved,
	};
}

<* The content of the graph's scene (the closure given to `Scene::show` in Rust's `Graph::show`). *>
fn void Graph.show_scene(&self, Ui* ui, SceneCall* c)
{
	Layout* layout = c.layout;
	// Draw the selection rectangle if there is one.
	bool has_selection_rect = false;
	Rect selection_rect;
	bool select = false;
	bool has_closest_socket = false;
	Socket closest_socket;
	bool has_socket_press_released = false;
	Socket socket_press_released;
	bool has_drag_released = false;
	PressedNode drag_released;
	// Alignment guide lines collected during a drag.
	List{GuideLine} guide_lines;
	guide_lines.init(tmem);

	// Check for interactions with the scene area.
	Response scene_resp = scene_response(ui);
	bool ptr_on_graph = scene_resp.hovered();

	// Check for selection rectangle and node dragging.
	GraphTempMemory* gmem = memory(ui.ctx, self.id);

	// Apply externally-provided selection if set.
	if (self.has_selected_nodes)
	{
		gmem.selection.nodes.clear();
		foreach (id : self.selected_nodes_) gmem.selection.nodes.add(id);
	}

	// Reset the selection dirty flag for this frame.
	gmem.selection.changed = false;

	// Take the previous frame's "pointer over a node frame" flag (it is re-accumulated from each node's
	// `contains_pointer()` as the nodes draw) so an edge in progress can connect to sockets from within a node frame.
	bool ptr_over_node_prev = gmem.ptr_over_node;
	gmem.ptr_over_node = false;

	// FIXME (from Rust): Here we grab the global pointer and transform its position to the graph scene space in order
	// to check for initialising node drag events. However, doing this means we run the risk of incorrectly responding
	// to events that should be captured by widgets floating above (like a window floating above the graph).
	PointerState* pointer = &ui.input().pointer;
	Pos2? ptr_global = pointer.interact_pos() ?? pointer.hover_pos();
	if (try ptr_global)
	{
		TSTransform from_global = ui.ctx.layer_transform_from_global(ui.layer_id()) ?? ts_transform::IDENTITY;
		Pos2 ptr_graph = from_global * ptr_global;

		// Only detect a socket that the pointer can press or connect to. Over the scene background, a press near a
		// socket starts an edge. Over a node frame, a press drags the node, so a socket there is only detectable as
		// the end of an edge in progress. An immutable graph detects no sockets, so its presses map to `SELECT`.
		bool edge_in_progress = gmem.has_pressed && gmem.pressed.action.kind == SOCKET;
		bool ptr_over_sockets = ptr_on_graph || (edge_in_progress && ptr_over_node_prev);
		if (!self.immutable_ && ptr_over_sockets)
		{
			if (try found = find_closest_socket(ptr_graph, layout, gmem, ui))
			{
				has_closest_socket = true;
				closest_socket = found;
			}
		}

		// Check for graph interactions.
		GraphInteraction interaction = graph_interaction(layout, pointer, has_closest_socket, closest_socket,
			ptr_on_graph, ptr_graph, gmem.has_pressed ? &gmem.pressed : null);

		// Move all selected nodes by a single delta (skip when immutable), keeping the group rigid (preserving its
		// relative layout) by translating every node by the same offset rather than snapping each independently. Per
		// axis, snap-align wins if a within-threshold edge/center is found; otherwise the axis falls back to snapping
		// the pressed node's target to the grid.
		if (!self.immutable_ && interaction.drag_nodes_delta != vec2::ZERO && gmem.has_pressed
			&& gmem.pressed.action.kind == DRAG_NODES && gmem.pressed.action.has_node)
		{
			PressedNode pressed_node = gmem.pressed.action.node;
			Vec2 raw = interaction.drag_nodes_delta;

			// The alignment threshold is configured in screen pixels; convert it to graph units via the live zoom so
			// the snap zone stays a constant on-screen size. Guard a missing/degenerate transform.
			float scale = live_scale(ui);
			Modifiers modifiers = ui.input().modifiers;
			bool align_on = self.align_ && !modifiers.contains(self.align_disable_modifier_);
			float threshold_px = self.has_align_threshold && math::is_finite(self.align_threshold_) && self.align_threshold_ > 0.0f
				? self.align_threshold_ : ui.style.interaction.interact_radius;
			float threshold = threshold_px / scale;

			// Per-axis alignment of the dragged group's bounding box to the surrounding (non-selected) nodes.
			AlignLineOpt line_x;
			AlignLineOpt line_y;
			if (align_on)
			{
				List{Rect} selected_rects;
				selected_rects.init(tmem);
				// Selected nodes, sorted for a deterministic order (Rust iterates a `HashSet`).
				NodeId[] selected_ids = gmem.selection.nodes.values(tmem);
				sort_ids(selected_ids);
				foreach (id : selected_ids)
				{
					Pos2? pos = layout.get(id);
					Vec2? size = gmem.node_sizes_.get(id);
					if (try pos && try size) selected_rects.push(rect::from_min_size(pos, size));
				}
				// Sort references by id for deterministic tie-breaks (HashMap order is unstable).
				NodeId[] ref_ids_all = layout.keys(tmem);
				sort_ids(ref_ids_all);
				List{NodeId} ref_ids;
				ref_ids.init(tmem);
				List{Rect} reference_rects;
				reference_rects.init(tmem);
				foreach (id : ref_ids_all)
				{
					if (gmem.selection.nodes.contains(id)) continue;
					Vec2? size = gmem.node_sizes_.get(id);
					if (catch size) continue;
					ref_ids.push(id);
					reference_rects.push(rect::from_min_size(layout.get(id)!!, size));
				}
				AlignAxes rect_lines = align_adjust(self.align_targets_, selected_rects.array_view(), reference_rects.array_view(), raw, threshold);
				AlignAxes socket_lines;
				if (self.align_targets_.sockets)
				{
					List{AlignSockets} selected;
					selected.init(tmem);
					foreach (id : selected_ids)
					{
						if (try s = align_sockets(gmem, layout, id)) selected.push(s);
					}
					List{AlignSockets} references;
					references.init(tmem);
					foreach (id : ref_ids)
					{
						if (try s = align_sockets(gmem, layout, id)) references.push(s);
					}
					socket_lines = socket_align_adjust(selected.array_view(), references.array_view(), raw, threshold);
				}
				line_x = nearer(socket_lines.x, rect_lines.x);
				line_y = nearer(socket_lines.y, rect_lines.y);
			}

			// Combine per axis: alignment, else snap fallback of the anchor's target.
			Pos2? anchor = layout.get(pressed_node.id);
			Vec2 delta = raw;
			if (line_x.has)
			{
				delta.x = raw.x + line_x.line.adjust;
			}
			else if (self.has_snap && @ok(anchor))
			{
				float cx = (anchor ?? pos2::ZERO).x;
				delta.x = snap_f32(self.snap_, self.snap_step_, cx + raw.x) - cx;
			}
			if (line_y.has)
			{
				delta.y = raw.y + line_y.line.adjust;
			}
			else if (self.has_snap && @ok(anchor))
			{
				float cy = (anchor ?? pos2::ZERO).y;
				delta.y = snap_f32(self.snap_, self.snap_step_, cy + raw.y) - cy;
			}

			// Record the aligning edges so a subtle guide can be drawn along them once the nodes are laid out.
			if (self.align_guides_)
			{
				if (line_x.has) guide_lines.push({ true, line_x.line });
				if (line_y.has) guide_lines.push({ false, line_y.line });
			}

			gmem.selection.nodes.@each(; NodeId n_id)
			{
				if (try pos = layout.get_ref(n_id)) *pos += delta;
			};
		}

		gmem.has_pressed = interaction.has_pressed;
		gmem.pressed = interaction.pressed;
		gmem.has_closest_socket = has_closest_socket;
		gmem.closest_socket = closest_socket;
		has_selection_rect = interaction.has_selection_rect;
		selection_rect = interaction.selection_rect;
		select = interaction.select;
		has_socket_press_released = interaction.has_socket_press_released;
		socket_press_released = interaction.socket_press_released;
		has_drag_released = interaction.has_drag_released;
		drag_released = interaction.drag_released;
	}

	// Snap node positions to whole graph-space units. Runs every frame (regardless of pointer presence) and after any
	// drag delta has been applied, so it normalises dragged, auto-laid-out, and loaded positions alike before the
	// nodes render. Nodes in an active drag are skipped: they're translated rigidly above (anchored on the pressed
	// node) to preserve the selection's relative layout.
	if (self.has_snap)
	{
		bool dragging = gmem.has_pressed && gmem.pressed.action.kind == DRAG_NODES;
		foreach (id : layout.keys(tmem))
		{
			if (dragging && gmem.selection.nodes.contains(id)) continue;
			Pos2* p = layout.get_ref(id)!!;
			*p = snap_pos(self.snap_, self.snap_step_, *p);
		}
	}

	// The whole selection moves with the pressed node, so the pressed node alone tells whether the drag moved the
	// nodes. Compare after snapping, so a drag back to the start counts as no move.
	if (has_drag_released)
	{
		Pos2? now = layout.get(drag_released.id);
		c.nodes_moved = !@ok(now) || (now ?? pos2::ZERO) != drag_released.position_at_origin;
	}

	// Paint the background rect.
	Rect visible_rect = ui.clip_rect();
	if (self.background_) paint_background(visible_rect, ui);

	// Paint some subtle dots to check camera movement.
	if (self.dot_grid_) paint_dot_grid(visible_rect, self.has_dot_grid_step, self.dot_grid_step_, ui);

	// Paint subtle guide lines along edges/centers aligning this frame.
	if (!guide_lines.is_empty())
	{
		paint_align_guides(guide_lines.array_view(), self.has_align_guide_stroke ? &self.align_guide_stroke_ : null, ui);
	}


	NodeIdSet visited;
	visited.init(tmem);

	Show show = {
		.graph_id = self.id,
		.graph_rect = c.graph_rect,
		.has_selection_rect = has_selection_rect,
		.selection_rect = selection_rect,
		.select = select,
		.has_closest_socket = has_closest_socket,
		.closest_socket = closest_socket,
		.has_socket_press_released = has_socket_press_released,
		.socket_press_released = socket_press_released,
		.visited = &visited,
		.layout = layout,
		.immutable = self.immutable_,
		.has_snap = self.has_snap,
		.snap = self.snap_,
		.snap_step = self.snap_step_,
	};

	c.content(ui, &show, c.user);

	// Draw the selection area if there is one. Rust paints it before the content; here it paints after, as the C3
	// egui orders the sublayers of a layer by when they were registered with `set_sublayer` (so `move_to_top` alone
	// would not lift it above the node sublayers registered after it).
	if (has_selection_rect) paint_selection_area(selection_rect, self.id, ui);

	prune_unused_nodes(self.id, &visited, ui);
	c.bounding_rect = ui.min_rect();

	// Snapshot selection only if it changed this frame.
	gmem = memory(ui.ctx, self.id);
	if (gmem.selection.changed)
	{
		c.has_selection_changed = true;
		c.selection_changed = gmem.selection.nodes.values(ui.ctx.frame_allocator());
		sort_ids(c.selection_changed);
	}
}

fn void sort_ids(NodeId[] ids) @private
{
	mergesort(ids, fn int(NodeId a, NodeId b) => a < b ? -1 : (a > b ? 1 : 0));
}

<* The scale of the ui's layer (pixels per graph unit), guarding a missing or degenerate transform. *>
fn float live_scale(Ui* ui) @private
{
	if (try t = ui.ctx.layer_transform_to_global(ui.layer_id()))
	{
		if (math::is_finite(t.scaling) && t.scaling > 0.0f) return t.scaling;
	}
	return 1.0f;
}

// --- Show, NodesCtx, EdgesCtx -------------------------------------------------------------------------------------

<* Instantiate the nodes of the graph (Rust: `Show::nodes`). Returns `self` to chain `edges`. *>
fn Show* Show.nodes(&self, Ui* ui, NodesFn content, void* user = null)
{
	NodesCtx ctx = {
		.graph_id = self.graph_id,
		.graph_rect = self.graph_rect,
		.has_selection_rect = self.has_selection_rect,
		.selection_rect = self.selection_rect,
		.select = self.select,
		.has_socket_press_released = self.has_socket_press_released,
		.socket_press_released = self.socket_press_released,
		.visited = self.visited,
		.layout = self.layout,
		.immutable = self.immutable,
		.has_snap = self.has_snap,
		.snap = self.snap,
		.snap_step = self.snap_step,
	};
	content(&ctx, ui, user);
	return self;
}

<* Instantiate the edges of the graph (Rust: `Show::edges`). Returns `self`. *>
fn Show* Show.edges(&self, Ui* ui, EdgesFn content, void* user = null)
{
	GraphTempMemory* gmem = memory(ui.ctx, self.graph_id);
	EdgesCtx ctx = {
		.graph_id = self.graph_id,
		.graph_rect_ = self.graph_rect,
		.has_selection_rect = self.has_selection_rect,
		.selection_rect = self.selection_rect,
		.has_closest_socket = self.has_closest_socket,
		.closest_socket = self.closest_socket,
		.edge_in_progress = @ok(edge_in_progress(gmem)),
		.memory = gmem,
		.immutable = self.immutable,
	};
	content(&ctx, ui, user);
	return self;
}

<* If a node didn't appear this update, it's likely because the user has removed the node from their graph, so we should stop tracking it. *>
fn void prune_unused_nodes(Id graph_id, NodeIdSet* visited, Ui* ui) @private
{
	GraphTempMemory* gmem = memory(ui.ctx, graph_id);
	foreach (id : gmem.node_sizes_.keys(tmem))
	{
		if (!visited.contains(id)) gmem.node_sizes_.remove(id);
	}
	foreach (id : gmem.sockets.keys(tmem))
	{
		if (visited.contains(id)) continue;
		if (try s = gmem.sockets.get(id)) s.free(gmem.allocator);
		gmem.sockets.remove(id);
	}
	foreach (id : gmem.node_positions.keys(tmem))
	{
		if (!visited.contains(id)) gmem.node_positions.remove(id);
	}
	foreach (id : gmem.selection.nodes.values(tmem))
	{
		if (!visited.contains(id)) gmem.selection.nodes.remove(id);
	}
	if (gmem.has_closest_socket && !visited.contains(gmem.closest_socket.node)) gmem.has_closest_socket = false;
	if (gmem.has_pressed)
	{
		PressAction* a = &gmem.pressed.action;
		if (a.kind == DRAG_NODES && a.has_node && !visited.contains(a.node.id)) gmem.has_pressed = false;
		if (a.kind == SOCKET && !visited.contains(a.socket.node)) gmem.has_pressed = false;
	}
}

<* Retrieves the position and normal of the specified input for the given node (Rust: `EdgesCtx::input`); `NOT_FOUND` if either the `node` or `input` do not exist. *>
fn PosNormal? EdgesCtx.input(&self, Ui* ui, NodeId node, sz input)
{
	GraphTempMemory* gmem = memory(ui.ctx, self.graph_id);
	NodeSockets* s = gmem.sockets.get_ref(node)!;
	return s.input(input);
}

<* Retrieves the position and normal of the specified output for the given node (Rust: `EdgesCtx::output`); `NOT_FOUND` if either the `node` or `output` do not exist. *>
fn PosNormal? EdgesCtx.output(&self, Ui* ui, NodeId node, sz output)
{
	GraphTempMemory* gmem = memory(ui.ctx, self.graph_id);
	NodeSockets* s = gmem.sockets.get_ref(node)!;
	return s.output(output);
}

<* If the user is in the progress of creating an edge, this returns the relevant info (Rust: `EdgesCtx::in_progress`); `NOT_FOUND` otherwise. *>
fn EdgeInProgress? EdgesCtx.in_progress(&self, Ui* ui) => edge_in_progress(memory(ui.ctx, self.graph_id));

<* The position and normal of output `a` and input `b`, for an edge from `a` to `b`. False if either socket does not exist. *>
fn bool EdgesCtx.edge_sockets(&self, EdgeKey e, PosNormal* a_out, PosNormal* b_in)
{
	NodeSockets*? a = self.memory.sockets.get_ref(e.a);
	NodeSockets*? b = self.memory.sockets.get_ref(e.b);
	if (catch a) return false;
	if (catch b) return false;
	PosNormal? o = a.output(e.output);
	PosNormal? i = b.input(e.input);
	if (catch o) return false;
	if (catch i) return false;
	*a_out = o;
	*b_in = i;
	return true;
}

<* The full rect occuppied by the graph widget (Rust: `EdgesCtx::graph_rect`). *>
fn Rect EdgesCtx.graph_rect(&self) => self.graph_rect_;

<* The path of this in-progress edge, in the given `shape`, so it can match the graph's other edges (Rust: `EdgeInProgress::path`). *>
fn Path EdgeInProgress.path(&self, EdgeShape shape, Allocator allocator = tmem)
{
	PosNormal start = { self.start.pos, self.start.normal };
	Vec2 end_normal = self.has_end_socket ? self.end_socket_normal : -self.start.normal;
	return shape.path(start, {}, { self.end_pos, end_normal }, allocator);
}

<*
 Short-hand for painting the in-progress edge with some reasonable defaults (Rust: `EdgeInProgress::show`).

 If you require custom styling of the in-progress edge, use `EdgeInProgress.show_styled`, `EdgeInProgress.path` or the
 individual fields to paint it however you wish.
*>
fn void EdgeInProgress.show(&self, Ui* ui, EdgeShape shape) => self.show_styled(ui, null, shape);

<*
 As `EdgeInProgress.show`, but with an optional `stroke` override (null: none), so the in-progress edge can match
 styled edges (Rust: `EdgeInProgress::show_styled`).

 When `stroke` is null, `ui.visuals().widgets.active.fg_stroke` is used.
*>
fn void EdgeInProgress.show_styled(&self, Ui* ui, Stroke* stroke, EdgeShape shape)
{
	Allocator allocator = ui.ctx.frame_allocator();
	Pos2[] pts = self.path(shape, allocator).flatten(edge::DEFAULT_DISTANCE_PER_POINT, allocator);
	Stroke s = stroke ? *stroke : ui.visuals().widgets.active.fg_stroke;
	ui.painter.add(shape::line(pts, s));
}

<* The edge that the user is in the progress of creating, if any. *>
fn EdgeInProgress? edge_in_progress(GraphTempMemory* gmem) @private
{
	if (!gmem.has_pressed || gmem.pressed.action.kind != SOCKET) return NOT_FOUND~;
	Socket socket = gmem.pressed.action.socket;
	NodeSockets* sockets = gmem.sockets.get_ref(socket.node)!;
	PosNormal pn = socket.kind == INPUT ? sockets.input(socket.index)! : sockets.output(socket.index)!;
	EdgeInProgress e = { .start = { socket, pn.pos, pn.normal } };
	if (gmem.has_closest_socket && gmem.closest_socket.kind != socket.kind)
	{
		Socket c = gmem.closest_socket;
		NodeSockets* cs = gmem.sockets.get_ref(c.node)!;
		PosNormal cpn = c.kind == INPUT ? cs.input(c.index)! : cs.output(c.index)!;
		e.end_pos = cpn.pos;
		e.has_end_socket = true;
		e.end_socket_kind = c.kind;
		e.end_socket_normal = cpn.normal;
	}
	else
	{
		e.end_pos = gmem.pressed.current_pos;
	}
	return e;
}

<* Find the socket that is closest to the given point (Rust also returns the squared distance). *>
fn Socket? find_closest_socket(Pos2 pos_graph, Layout* layout, GraphTempMemory* gmem, Ui* ui) @private
{
	bool found = false;
	Socket closest;
	float closest_d_sq;
	float socket_radius = math::min(ui.spacing().interact_size.x, ui.spacing().interact_size.y);
	Rect visible_rect = ui.clip_rect();
	float socket_radius_sq = socket_radius * socket_radius;
	// Visit the nodes in id order for a deterministic result (Rust iterates a `HashMap`).
	NodeId[] ids = layout.keys(tmem);
	sort_ids(ids);
	foreach (n_id : ids)
	{
		// Only check visible nodes.
		Vec2? size = gmem.node_sizes_.get(n_id);
		if (catch size) continue;
		Rect rect = rect::from_min_size(layout.get(n_id)!!, size);
		if (!visible_rect.intersects(rect)) continue;
		NodeSockets*? sockets = gmem.sockets.get_ref(n_id);
		if (catch sockets) continue;
		for (int k = 0; k < 2; k++)
		{
			SocketPos[] list = k == 0 ? sockets.inputs_ : sockets.outputs_;
			foreach (s : list)
			{
				float dist_sq = pos_graph.distance_sq(s.pos);
				if (dist_sq < socket_radius_sq && (!found || dist_sq < closest_d_sq))
				{
					found = true;
					closest = { n_id, k == 0 ? INPUT : OUTPUT, s.index };
					closest_d_sq = dist_sq;
				}
			}
		}
	}
	if (!found) return NOT_FOUND~;
	return closest;
}

<* Interpret some basic interactions from the state of the graph and recent input. *>
fn GraphInteraction graph_interaction(Layout* layout, PointerState* pointer, bool has_closest_socket, Socket closest_socket,
	bool ptr_on_graph, Pos2 ptr_graph, Pressed* pressed) @private
{
	GraphInteraction out;
	if (pressed)
	{
		// Check for selecting/dragging.
		switch (pressed.action.kind)
		{
			case DRAG_NODES:
				if (pressed.action.has_node)
				{
					// Determine the drag delta.
					Vec2 delta = ptr_graph - pressed.origin_pos;
					Pos2 target = pressed.action.node.position_at_origin + delta;
					if (try current = layout.get(pressed.action.node.id)) out.drag_nodes_delta = target - current;
				}
			case SELECT:
				out.has_selection_rect = true;
				out.selection_rect = rect::from_two_pos(pressed.origin_pos, ptr_graph);
			case SOCKET:
				break;
		}
		// The press action has ended.
		if (pointer.primary_released())
		{
			switch (pressed.action.kind)
			{
				case SELECT:
					out.select = true;
				case SOCKET:
					out.has_socket_press_released = true;
					out.socket_press_released = pressed.action.socket;
				case DRAG_NODES:
					out.has_drag_released = pressed.action.has_node;
					out.drag_released = pressed.action.node;
			}
		}
		else
		{
			out.has_pressed = true;
			out.pressed = *pressed;
			out.pressed.current_pos = ptr_graph;
		}
	}
	// Check for the beginning of a socket press or rectangular selection.
	else if (ptr_on_graph && pointer.button_down(PRIMARY) && pointer.button_pressed(PRIMARY))
	{
		// Choose which press action based on whether or not a socket was pressed.
		PressAction action;
		if (has_closest_socket)
		{
			action = { .kind = SOCKET, .socket = closest_socket };
		}
		else
		{
			out.has_selection_rect = true;
			out.selection_rect = rect::from_two_pos(ptr_graph, ptr_graph);
			action = { .kind = SELECT };
		}
		out.has_pressed = true;
		out.pressed = { false, ptr_graph, ptr_graph, action };
	}
	return out;
}

// --- Painting ----------------------------------------------------------------------------------------------------

<* Rust's saturating `f32 as i32` cast (NaN gives 0). *>
fn int sat_i32(float v) @private
{
	if (v != v) return 0;
	if (v >= 2147483647.0f) return int::max;
	if (v <= -2147483648.0f) return int::min;
	return (int)v;
}

<* Paint a subtle dot grid to check camera movement. *>
fn void paint_dot_grid(Rect visible_rect, bool has_base_step, float base_step, Ui* ui) @private
{
	// Fall back to the style's interaction size, ignoring a non-positive or non-finite override (which would produce
	// a degenerate, unbounded grid).
	float base = has_base_step && math::is_finite(base_step) && base_step > 0.0f ? base_step : ui.spacing().interact_size.y;
	float dot_step = dot_grid_step(base, visible_rect);
	Color32 color = ui.style.noninteractive().bg_stroke.color;
	long x0 = sat_i32(visible_rect.min.x / dot_step);
	long x1 = sat_i32(visible_rect.max.x / dot_step);
	long y0 = sat_i32(visible_rect.min.y / dot_step);
	long y1 = sat_i32(visible_rect.max.y / dot_step);
	for (long x_dot = x0; x_dot <= x1; x_dot++)
	{
		for (long y_dot = y0; y_dot <= y1; y_dot++)
		{
			ui.painter.circle_filled({ (float)x_dot * dot_step, (float)y_dot * dot_step }, 0.5f, color);
		}
	}
}

<*
 The dot grid step, doubled as needed from `base_step` to bound the number of dots covering `visible_rect` (Rust:
 the private `dot_grid_step`).

 Without a bound the per-frame cost grows with the visible scene area (e.g. when zoomed out on a large window).
 Power-of-two multiples keep coarser grids aligned with finer ones as the zoom changes.
*>
fn float dot_grid_step(float base_step, Rect visible_rect)
{
	// The maximum number of dots painted per frame.
	const float MAX_DOTS = 16_384.0f;
	float dots = (visible_rect.width() / base_step) * (visible_rect.height() / base_step);
	if (dots > MAX_DOTS)
	{
		// log2 as ln / ln 2: freestanding wasm (C3's no-libc math) has `logf` but no `log2f`.
		int exp = sat_i32(math::ceil(math::ln(math::sqrt(dots / MAX_DOTS)) / (float)math::LN2));
		return base_step * math::pow(2.0f, (float)exp);
	}
	return base_step;
}

<* Paint the background rect. *>
fn void paint_background(Rect visible_rect, Ui* ui) @private
{
	WidgetVisuals* vis = ui.style.noninteractive();
	Stroke stroke = vis.bg_stroke;
	stroke.width = 0.0f;
	ui.painter.rect(visible_rect, corner_radius::ZERO, vis.bg_fill, stroke, INSIDE);
}

<*
 Paint the selection area rectangle above the nodes.

 The rectangle paints on a sublayer of the ui's layer, as do the node frames and sockets. `move_to_top` sorts it after
 those sibling sublayers, and egui keeps all sublayers directly above their parent, so areas such as windows above the
 graph stay above the rectangle.
*>
fn void paint_selection_area(Rect sel_rect, Id graph_id, Ui* ui) @private
{
	LayerId parent = ui.layer_id();
	LayerId layer = { parent.order, graph_id.with("selection") };
	Context* ctx = ui.ctx;
	ctx.set_sublayer(parent, layer);
	ctx.move_to_top(layer);
	if (try transform = ctx.layer_transform_to_global(parent)) ctx.set_transform_layer(layer, transform);
	Color32 color = ui.visuals().weak_text_color();
	Color32 fill = color.linear_multiply(0.125f);
	Stroke stroke = { 1.0f, color };
	Painter painter = ui.painter.with_layer_id(layer);
	painter.rect(sel_rect, corner_radius::ZERO, fill, stroke, INSIDE);
}

// --- Memory and selection -----------------------------------------------------------------------------------------

<* Combines the given id source with the `Graph` type to produce a unique `Id` (Rust: `egui_graph::id`, which salts with the `TypeId` of `Graph`). *>
fn Id id(String id_src) => egui::id::new("egui_graph::Graph").with(id_src);

<* The graph's temporary memory for the given graph ID, created if missing. *>
fn GraphTempMemory* memory(Context* ctx, Id graph_id) @private
{
	IdTypeMap* data = ctx.data();
	GraphTempMemory* gmem = data.get_or_default(graph_id, GraphTempMemory);
	if (!gmem.allocator) gmem.init(data.allocator);
	return gmem;
}

<*
 Access the graph's temporary memory for the given graph ID (Rust: `with_graph_memory`).

 This allows reading graph state like node sizes without cloning. If no memory exists for the graph ID, a default
 `GraphTempMemory` is created and stored.
*>
fn void with_graph_memory(Context* ctx, Id graph_id, GraphMemoryFn f, void* user = null) => f(memory(ctx, graph_id), user);

<* The graph's temporary memory (a C3 shortcut for `with_graph_memory`). Valid while the context keeps the graph's temp data. *>
fn GraphTempMemory* graph_memory(Context* ctx, Id graph_id) => memory(ctx, graph_id);

<* Checks if a node with the given ID is currently selected in the specified graph (Rust: `is_node_selected`). *>
fn bool is_node_selected(Ui* ui, Id graph_id, NodeId node_id) => memory(ui.ctx, graph_id).selection.nodes.contains(node_id);

// --- View math ----------------------------------------------------------------------------------------------------

<*
 Rescale `scene_rect` so that egui's `Scene` reproduces the previous effective scale (pixels-per-world-unit) at the
 new viewport size, holding the scene center fixed (Rust: the private `maintain_zoom_scene_rect`).

 Returns `scene_rect` unchanged when the size did not change or the inputs are degenerate. See `MAINTAIN_ZOOM`.
*>
fn Rect maintain_zoom_scene_rect(Rect scene_rect, Vec2 prev, Vec2 cur, Rangef zoom_range)
{
	if (prev == cur) return scene_rect;
	float? scale = scene_scale(scene_rect, prev, zoom_range);
	if (catch scale) return scene_rect;
	// Using the same scalar on both axes makes `scene_rect` adopt the viewport aspect ratio - the steady-state shape
	// egui itself produces - while keeping the center fixed. Next frame egui's fit yields `scale` again.
	return rect::from_center_size(scene_rect.center(), cur / scale);
}

<* The scale (pixels-per-world-unit) with which egui's `Scene` fits `scene_rect` into a viewport of `viewport_size`; `NOT_FOUND` when the inputs are degenerate. *>
fn float? scene_scale(Rect scene_rect, Vec2 viewport_size, Rangef zoom_range) @private
{
	Vec2 size = scene_rect.size();
	if (!scene_rect.is_finite() || size.x <= 0.0f || size.y <= 0.0f) return NOT_FOUND~;
	// The binding (letterbox) axis, i.e. the smaller ratio, sets the scale, clamped to the same range egui enforces.
	Vec2 ratio = viewport_size / size;
	float scale = zoom_range.clamp(f32_min(ratio.x, ratio.y));
	if (!(math::is_finite(scale) && scale > 0.0f)) return NOT_FOUND~;
	return scale;
}

<*
 Translate `scene_rect` so that egui's `Scene` pans the view by `delta` screen pixels within a viewport of
 `viewport_size` (Rust: the private `pan_scene_rect`).

 Returns `scene_rect` unchanged when the inputs are degenerate.
*>
fn Rect pan_scene_rect(Rect scene_rect, Vec2 viewport_size, Rangef zoom_range, Vec2 delta)
{
	float? scale = scene_scale(scene_rect, viewport_size, zoom_range);
	if (catch scale) return scene_rect;
	if (!math::is_finite(delta.x) || !math::is_finite(delta.y)) return scene_rect;
	return scene_rect.translate(delta / scale);
}

<*
 The auto-pan velocity for the current input, in screen pixels per second.

 This is zero unless the primary button holds a drag whose press `action` pans the view. `viewport` is the graph area
 in the coordinates of `ui`.
*>
fn Vec2 drag_pan_velocity(Ui* ui, AutoPan auto_pan, Rect viewport, PressAction* action, bool immutable) @private
{
	if (!action || !drag_pans(action, immutable)) return vec2::ZERO;
	// A press that is still a possible click does not pan, so that a click on a node near the edge does not move the
	// view.
	PointerState* pointer = &ui.input().pointer;
	bool dragging = pointer.primary_down() && pointer.is_decidedly_dragging();
	if (!dragging) return vec2::ZERO;
	Pos2? ptr_global = pointer.interact_pos();
	if (catch ptr_global) return vec2::ZERO;
	Pos2 ptr = ptr_global;
	if (try t = ui.ctx.layer_transform_from_global(ui.layer_id())) ptr = t * ptr_global;
	return auto_pan_velocity(auto_pan, viewport, ptr);
}

<*
 Whether a drag with the given press action pans the view near the edge of the graph area (Rust: the private
 `drag_pans`).

 An immutable graph has no node drags or edges, so only a rectangle selection pans it.
*>
fn bool drag_pans(PressAction* action, bool immutable) => action.kind == SELECT || !immutable;

<*
 The auto-pan velocity, in screen pixels per second, for a pointer at `ptr` over the graph area `viewport` (Rust: the
 private `auto_pan_velocity`). See `AutoPan`.

 Returns zero for a margin or speed that is not positive and finite.
*>
fn Vec2 auto_pan_velocity(AutoPan auto_pan, Rect viewport, Pos2 ptr)
{
	float margin = auto_pan.margin;
	float max_speed = auto_pan.max_speed;
	if (!(math::is_finite(margin) && margin > 0.0f) || !(math::is_finite(max_speed) && max_speed > 0.0f)
		|| !math::is_finite(ptr.x) || !math::is_finite(ptr.y))
	{
		return vec2::ZERO;
	}
	// The depth of `p` into the band along each edge, as a fraction of the margin, signed toward the nearer edge.
	Vec2 v;
	for (int axis = 0; axis < 2; axis++)
	{
		float min = viewport.min[axis];
		float max = viewport.max[axis];
		float p = ptr[axis];
		float into_max = (p - (max - margin)) / margin;
		float into_min = (min + margin - p) / margin;
		v[axis] = math::clamp(into_max, 0.0f, 1.0f) - math::clamp(into_min, 0.0f, 1.0f);
	}
	return v * max_speed;
}

// --- Snapping and alignment ---------------------------------------------------------------------------------------

<*
 Snap a scalar to a multiple of `step` according to `snap` (Rust: `snap_f32`).

 A non-positive or non-finite `step`, or a non-finite input, is returned unchanged so a bad step can't poison the
 layout with `NaN`.
*>
fn float snap_f32(Snap snap, float step, float v)
{
	if (!math::is_finite(v) || !math::is_finite(step) || step <= 0.0f) return v;
	switch (snap)
	{
		case ROUND: return math::round(v / step) * step;
		case FLOOR: return math::floor(v / step) * step;
	}
}

<* Snap each axis of a position to a multiple of `step` (Rust: `snap_pos`). See `snap_f32`. *>
fn Pos2 snap_pos(Snap snap, float step, Pos2 p) => { snap_f32(snap, step, p.x), snap_f32(snap, step, p.y) };

<* Snap each axis of a vector to a multiple of `step` (Rust: `snap_vec`). See `snap_f32`. *>
fn Vec2 snap_vec(Snap snap, float step, Vec2 v) => { snap_f32(snap, step, v.x), snap_f32(snap, step, v.y) };

<*
 Align a selection of nodes onto a common line, tidying up the layout (Rust: `align_nodes`).

 The chosen feature (`by`) of each node is unified onto the *mean* of that feature: e.g. with `CENTER` the nodes'
 centers all move onto the average center. When `alignment` is null (Rust: `None`), the orientation is inferred from
 the spread of the nodes' centers - nodes spread more vertically become a `COLUMN` (shared x), otherwise a `ROW`
 (shared y).

 `sizes` (e.g. from `GraphTempMemory.node_sizes`) is consulted only for `CENTER` and `MAX`; a node missing from
 `sizes` is treated as zero-sized. Nodes absent from `layout`, or whose position is non-finite, are ignored. Returns
 the `Alignment` applied, or fails with `NOT_FOUND` (Rust: `None`) if fewer than two nodes resolve (in which case
 `layout` is left untouched).

 Positions are written exactly as computed. Callers that snap node positions (e.g. via `Graph.snap`) need not snap the
 result themselves: rendering the graph re-snaps every node to the grid, so a fractional mean lands on the grid on the
 same frame.
*>
fn Alignment? align_nodes(Layout* layout, NodeId[] nodes, NodeSizes* sizes, AlignBy by, Alignment* alignment = null)
{
	// Resolve the nodes that are actually present with a finite position.
	List{NodeSize} resolved;
	resolved.init(tmem);
	List{Pos2} positions;
	positions.init(tmem);
	foreach (id : nodes)
	{
		Pos2? pos = layout.get(id);
		if (catch pos) continue;
		if (!math::is_finite(pos.x) || !math::is_finite(pos.y)) continue;
		resolved.push({ id, sizes.get(id) ?? vec2::ZERO });
		positions.push(pos);
	}
	if (resolved.len() < 2) return NOT_FOUND~;

	// The fraction of a node's size added to its top-left to reach the feature.
	float frac;
	switch (by)
	{
		case MIN: frac = 0.0f;
		case CENTER: frac = 0.5f;
		case MAX: frac = 1.0f;
	}

	// Infer the orientation from the centers' spread when not given.
	Alignment al;
	if (alignment)
	{
		al = *alignment;
	}
	else
	{
		Pos2[] centers = mem::temp_array(Pos2, resolved.len());
		foreach (i, r : resolved) centers[i] = positions[i] + r.size * 0.5f;
		al = infer_alignment(centers);
	}
	int axis = al == COLUMN ? 0 : 1;

	// The shared line is the mean of the feature on the unified axis.
	float sum = 0.0f;
	foreach (i, r : resolved) sum += (positions[i] + r.size * frac)[axis];
	float target = sum / (float)resolved.len();

	// Solve each node's top-left so its feature lands on `target`.
	foreach (r : resolved)
	{
		if (try pos = layout.get_ref(r.id)) (*pos)[axis] = target - r.size[axis] * frac;
	}
	return al;
}

<*
 Infer the orientation to align a set of points into from their spread: a wider vertical spread suggests a `COLUMN`
 (unify x), otherwise a `ROW` (unify y) (Rust: the private `infer_alignment`). Non-finite points are ignored; ties and
 the degenerate all-coincident case resolve to `COLUMN`.
*>
fn Alignment infer_alignment(Pos2[] points)
{
	Pos2 min = { float::inf, float::inf };
	Pos2 max = { -float::inf, -float::inf };
	foreach (p : points)
	{
		if (!math::is_finite(p.x) || !math::is_finite(p.y)) continue;
		min = { f32_min(min.x, p.x), f32_min(min.y, p.y) };
		max = { f32_max(max.x, p.x), f32_max(max.y, p.y) };
	}
	Vec2 spread = max - min;
	// `>=` (and `false` for the NaN no-finite-points case) defaults to a column.
	return spread.y >= spread.x || spread.y != spread.y ? COLUMN : ROW;
}

<*
 A matched alignment on one axis: how far to nudge the drag delta, and where (and over what perpendicular span) to
 draw the guide line (Rust: the private `AlignLine`).
*>
struct AlignLine
{
	<* The amount to add to the raw drag delta on this axis so the features coincide. *>
	float adjust;
	<* The aligned coordinate on this axis (where the guide line sits). *>
	float pos;
	<* The perpendicular extent the guide line spans (covering both the dragged group and the matched reference node). *>
	Rangef span;
}

<* `Option<AlignLine>`. *>
struct AlignLineOpt
{
	bool has;
	AlignLine line;
}

<* The per-axis alignments `(x, y)` of `align_adjust` and `socket_align_adjust`. *>
struct AlignAxes
{
	AlignLineOpt x;
	AlignLineOpt y;
}

<* The sockets of a node at its current layout position, for socket alignment (Rust: the private `AlignSockets`). *>
struct AlignSockets
{
	egui::Direction flow;
	Pos2[] inputs;
	Pos2[] outputs;
}

<*
 Per-axis snap-alignment of a dragged group to the surrounding nodes (Rust: the private `align_adjust`).

 The dragged group's bounding box (the union of `selected_rects`) is moved by `raw_delta`, then each axis is matched
 against the `reference_rects`: edges are compared with edges and centers with centers (per `targets`), and the
 closest candidate within `threshold` (in graph units) wins. Returns none on an axis with no candidate within range.
*>
fn AlignAxes align_adjust(AlignTargets targets, Rect[] selected_rects, Rect[] reference_rects, Vec2 raw_delta, float threshold)
{
	AlignAxes out;
	if (selected_rects.len == 0 || reference_rects.len == 0 || !math::is_finite(threshold) || threshold <= 0.0f
		|| !(targets.edges || targets.centers))
	{
		return out;
	}
	// The dragged group's bounding box at the target (post-delta) position.
	Rect bbox = selected_rects[0];
	foreach (r : selected_rects[1..]) bbox = bbox.union_(r);
	Rect target = bbox.translate(raw_delta);

	// Keep the smallest within-threshold match (`reference - dragged`) for an axis, tracking the reference rect so the
	// guide can span both nodes.
	BestMatch best_x;
	BestMatch best_y;
	foreach (r : reference_rects)
	{
		if (targets.edges)
		{
			// Any dragged x-edge may align to any reference x-edge (covers both same-edge alignment and edge-to-edge
			// "touching").
			best_x.consider(threshold, target.min.x, r.min.x, r);
			best_x.consider(threshold, target.min.x, r.max.x, r);
			best_x.consider(threshold, target.max.x, r.min.x, r);
			best_x.consider(threshold, target.max.x, r.max.x, r);
			best_y.consider(threshold, target.min.y, r.min.y, r);
			best_y.consider(threshold, target.min.y, r.max.y, r);
			best_y.consider(threshold, target.max.y, r.min.y, r);
			best_y.consider(threshold, target.max.y, r.max.y, r);
		}
		if (targets.centers)
		{
			best_x.consider(threshold, target.center().x, r.center().x, r);
			best_y.consider(threshold, target.center().y, r.center().y, r);
		}
	}
	// A vertical guide (x-axis match) spans the y extent of both nodes; a horizontal guide spans their x extent.
	if (best_x.has)
	{
		Rect r = best_x.rect;
		out.x = { true, { best_x.adjust, best_x.pos, rangef::new(f32_min(target.min.y, r.min.y), f32_max(target.max.y, r.max.y)) } };
	}
	if (best_y.has)
	{
		Rect r = best_y.rect;
		out.y = { true, { best_y.adjust, best_y.pos, rangef::new(f32_min(target.min.x, r.min.x), f32_max(target.max.x, r.max.x)) } };
	}
	return out;
}

<* The best match of one axis of `align_adjust`: `(adjust, pos, reference rect)`. *>
struct BestMatch @private
{
	bool has;
	float adjust;
	float pos;
	Rect rect;
}

fn void BestMatch.consider(&self, float threshold, float dragged, float reference, Rect r)
{
	float adjust = reference - dragged;
	if (math::abs(adjust) <= threshold && (!self.has || math::abs(adjust) < math::abs(self.adjust)))
	{
		*self = { true, adjust, reference, r };
	}
}

<*
 The sockets of node `id` at its position in `layout`.

 The recorded sockets are from the frame in which the node last drew, so they move by the distance the node has moved
 since. Allocated with tmem.
*>
fn AlignSockets? align_sockets(GraphTempMemory* gmem, Layout* layout, NodeId id) @private
{
	NodeSockets* sockets = gmem.sockets.get_ref(id)!;
	Vec2 shift = layout.get(id)! - gmem.node_positions.get(id)!;
	AlignSockets out = { sockets.flow, mem::temp_array(Pos2, sockets.inputs_.len), mem::temp_array(Pos2, sockets.outputs_.len) };
	foreach (i, s : sockets.inputs_) out.inputs[i] = s.pos + shift;
	foreach (i, s : sockets.outputs_) out.outputs[i] = s.pos + shift;
	return out;
}

<*
 Per-axis snap-alignment of the sockets of a dragged group to the sockets of the surrounding nodes (Rust: the private
 `socket_align_adjust`).

 The `selected` sockets move by `raw_delta`. Each dragged output is then matched with each reference input downstream
 of it, and each dragged input with each reference output upstream of it. Only nodes of the same flow match, and only
 on the axis across their flow. The closest match within `threshold` (in graph units) wins. The guide line runs
 between the two sockets.
*>
fn AlignAxes socket_align_adjust(AlignSockets[] selected, AlignSockets[] references, Vec2 raw_delta, float threshold)
{
	AlignAxes out;
	if (!math::is_finite(threshold) || threshold <= 0.0f) return out;
	foreach (&d : selected)
	{
		Vec2 downstream = output_normal(d.flow);
		// A flow along y aligns sockets on x, and the reverse.
		bool across_x = downstream.x == 0.0f;
		AlignLineOpt* best = across_x ? &out.x : &out.y;
		int across = across_x ? 0 : 1;
		int along = across_x ? 1 : 0;
		foreach (&r : references)
		{
			if (r.flow != d.flow) continue;
			// In each pair, the second socket is the reference: downstream pairs (dragged output, reference input),
			// then upstream pairs (dragged input, reference output).
			for (int pass = 0; pass < 2; pass++)
			{
				Pos2[] dragged_list = pass == 0 ? d.outputs : d.inputs;
				Pos2[] reference_list = pass == 0 ? r.inputs : r.outputs;
				foreach (dragged0 : dragged_list)
				{
					Pos2 dragged = dragged0 + raw_delta;
					foreach (reference : reference_list)
					{
						Vec2 flow_dir = pass == 0 ? reference - dragged : dragged - reference;
						if (!(flow_dir.dot(downstream) > 0.0f)) continue;
						float adjust = reference[across] - dragged[across];
						if (math::abs(adjust) <= threshold && (!best.has || math::abs(adjust) < math::abs(best.line.adjust)))
						{
							*best = { true, { adjust, reference[across], rangef::new(dragged[along], reference[along]).as_positive() } };
						}
					}
				}
			}
		}
	}
	return out;
}

<* The alignment of `a` and `b` that moves the dragged nodes the least. A tie keeps `a` (Rust: the private `nearer`). *>
fn AlignLineOpt nearer(AlignLineOpt a, AlignLineOpt b)
{
	if (a.has && b.has && math::abs(b.line.adjust) < math::abs(a.line.adjust)) return b;
	return a.has ? a : b;
}

<*
 Paint the subtle alignment guide lines collected during a drag. An x-axis match draws a vertical line, a y-axis
 match a horizontal one. Drawn in graph space; the stroke width is treated as screen pixels and scaled so the line
 stays a constant on-screen thickness.
*>
fn void paint_align_guides(GuideLine[] lines, Stroke* guide_stroke, Ui* ui) @private
{
	float scale = live_scale(ui);
	// Default to a faint 1px line in the selection colour at reduced opacity.
	Stroke base = guide_stroke ? *guide_stroke : { 1.0f, ui.visuals().selection.stroke.color.gamma_multiply(0.5f) };
	Stroke stroke = { base.width / scale, base.color };
	foreach (g : lines)
	{
		if (g.is_x_axis)
		{
			// Vertical line at x = pos, spanning the y extent.
			ui.painter.vline(g.line.pos, g.line.span, stroke);
		}
		else
		{
			// Horizontal line at y = pos, spanning the x extent.
			ui.painter.hline(g.line.span, g.line.pos, stroke);
		}
	}
}

<* Constructors and constants of `Graph` (Rust: `impl Graph`). *>
module egui_graph::graph;
import egui_graph, egui, emath;

<* The default zoom range (Rust: `Graph::DEFAULT_ZOOM_RANGE`). Allows zooming out 4x, but does not allow zooming in past the pixel-perfect default level. *>
const Rangef DEFAULT_ZOOM_RANGE = { 0.25f, 1.0f };
<* Rust: `Graph::DEFAULT_CENTER_VIEW`. *>
const bool DEFAULT_CENTER_VIEW = false;
<* The default `ResizeBehavior` (Rust: `Graph::DEFAULT_RESIZE_BEHAVIOR`). *>
const ResizeBehavior DEFAULT_RESIZE_BEHAVIOR = MAINTAIN_ZOOM;
<* The default `AutoPan` (Rust: `Graph::DEFAULT_AUTO_PAN`, `Some(AutoPan::DEFAULT)`). Auto-pan is enabled by default. *>
const AutoPan DEFAULT_AUTO_PAN = auto_pan::DEFAULT;
<* The default snapping mode (Rust: `Graph::DEFAULT_SNAP`, `Some(Snap::Round)`). Snaps node positions and frame sizes to the nearest whole graph-space unit. *>
const Snap DEFAULT_SNAP = ROUND;
<* The default snapping granularity, in graph-space units (Rust: `Graph::DEFAULT_SNAP_STEP`). *>
const float DEFAULT_SNAP_STEP = 1.0f;
<* Snap-align is enabled by default (Rust: `Graph::DEFAULT_ALIGN`). *>
const bool DEFAULT_ALIGN = true;
<* By default, alignment considers edges and sockets, but not centers (centers can feel busy) (Rust: `Graph::DEFAULT_ALIGN_TARGETS`). *>
const AlignTargets DEFAULT_ALIGN_TARGETS = align_targets::DEFAULT;
<* The default modifier held to temporarily disable alignment (Rust: `Graph::DEFAULT_ALIGN_DISABLE_MODIFIER`). *>
const Modifiers DEFAULT_ALIGN_DISABLE_MODIFIER = egui::modifiers::ALT;
<* Subtle alignment guide lines are drawn by default (Rust: `Graph::DEFAULT_ALIGN_GUIDES`). *>
const bool DEFAULT_ALIGN_GUIDES = true;
<*
 The default align threshold, in screen pixels, is unset: the style's `interaction.interact_radius` is used
 (Rust: `Graph::DEFAULT_ALIGN_THRESHOLD`, `None`; here the `Option` is the flag `Graph.has_align_threshold`, and
 this is its default).
*>
const bool DEFAULT_ALIGN_THRESHOLD = false;
<*
 The default align guide stroke is unset: a subtle stroke from the style's selection colour is used
 (Rust: `Graph::DEFAULT_ALIGN_GUIDE_STROKE`, `None`; here the `Option` is the flag `Graph.has_align_guide_stroke`,
 and this is its default).
*>
const bool DEFAULT_ALIGN_GUIDE_STROKE = false;

<* Begin building the new graph widget (Rust: `Graph::new`); its id is `egui_graph::id(id_src)`. *>
fn Graph new(String id_src) => from_id(egui_graph::id(id_src));

<* The same as `graph::new`, but allows providing an `Id` directly (Rust: `Graph::from_id`). *>
fn Graph from_id(Id id)
{
	return {
		.background_ = true,
		.dot_grid_ = true,
		.zoom_range_ = DEFAULT_ZOOM_RANGE,
		.center_view_ = DEFAULT_CENTER_VIEW,
		.resize_behavior_ = DEFAULT_RESIZE_BEHAVIOR,
		.has_auto_pan = true,
		.auto_pan_ = DEFAULT_AUTO_PAN,
		.id = id,
		.has_snap = true,
		.snap_ = DEFAULT_SNAP,
		.snap_step_ = DEFAULT_SNAP_STEP,
		.align_ = DEFAULT_ALIGN,
		.align_targets_ = DEFAULT_ALIGN_TARGETS,
		.align_disable_modifier_ = DEFAULT_ALIGN_DISABLE_MODIFIER,
		.align_guides_ = DEFAULT_ALIGN_GUIDES,
	};
}

<* Constants of `AutoPan` (Rust: `impl AutoPan`). *>
module egui_graph::auto_pan;
import egui_graph;

<* A 32 pixel margin with a maximum speed of 1000 pixels per second (Rust: `AutoPan::DEFAULT`, also `Default`). *>
const AutoPan DEFAULT = { 32.0f, 1000.0f };

<* Constants of `AlignTargets` (Rust: `impl Default for AlignTargets`). *>
module egui_graph::align_targets;
import egui_graph;

<* Edges and sockets, not centers (Rust: `AlignTargets::default()`). *>
const AlignTargets DEFAULT = { .edges = true, .centers = false, .sockets = true };
