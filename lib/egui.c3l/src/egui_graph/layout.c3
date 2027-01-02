<*
 Socket-aware automatic layout of nodes (Rust: `egui_graph::layout`, src/layout/mod.rs, the `layout` feature).

 A dependency-free, port-aware layered ("Sugiyama") layout: nodes are assigned to layers along the flow direction,
 ordered within layers to minimise edge crossings, and positioned so that edges run as straight as possible - all
 computed per *socket* connection point rather than per node centre, following Schulze, Spönemann and von Hanxleden,
 "Drawing Layered Graphs with Port Constraints" (JVLC 2014).

 C3 shape: Rust's `impl IntoIterator<Item = (NodeId, LayoutNode)>` arguments are slices of `LayoutEntry`, the edges
 `((NodeId, OutputIx), (NodeId, InputIx))` are `EdgeKey`s, `impl Into<LayoutParams>` is a `LayoutParams` (make one
 from a flow with `layout_params::new(flow)`), and `layout_routed`'s `(Layout, EdgeRoutes)` is a `RoutedLayout`. The
 results are allocated with the `allocator` passed first; scratch memory comes from `tmem`.
*>
module egui_graph;
import emath, egui, egui_graph::sugiyama, std::math @norecurse, std::collections::list, std::collections::map, std::sort;

<* Rust's `f32::min`: the smaller value, ignoring a NaN. *>
fn float f32_min(float a, float b)
{
	if (a != a) return b;
	if (b != b) return a;
	return a < b ? a : b;
}

<* Rust's `f32::max`: the larger value, ignoring a NaN. *>
fn float f32_max(float a, float b)
{
	if (a != a) return b;
	if (b != b) return a;
	return a > b ? a : b;
}

<* How a `LayoutNode` places the sockets of one side (Rust: the private `LayoutSockets`). *>
enum LayoutSocketsKind : char
{
	EVENLY_SPACED,
	<* Cross-axis offsets relative to the node's top-left corner. *>
	EXPLICIT,
}

<* Socket positions along a node's edge, mirroring `SocketLayout` (Rust: the private `LayoutSockets`). *>
struct LayoutSockets
{
	LayoutSocketsKind kind;
	sz count;
	<* The explicit offsets, borrowed from the caller. *>
	float[] offsets;
}

<* Per-node input to `layout`: the node's size and the layout of its sockets (Rust: `LayoutNode`). Build with `layout_node::new`. *>
struct LayoutNode
{
	Vec2 size;
	float socket_padding_;
	LayoutSockets inputs_;
	LayoutSockets outputs_;
	bool has_flow;
	egui::Direction flow_;
}

<*
 The padding used when deriving evenly spaced socket positions (Rust: `LayoutNode::socket_padding`).

 Pass `socket_padding` for exact agreement with the socket positions used when rendering nodes. Defaults to `0.0`.
*>
fn LayoutNode LayoutNode.socket_padding(self, float padding)
{
	self.socket_padding_ = padding;
	return self;
}

<* The number of input sockets, evenly spaced along the node's edge (Rust: `LayoutNode::inputs`). *>
fn LayoutNode LayoutNode.inputs(self, sz count)
{
	self.inputs_ = { EVENLY_SPACED, count, {} };
	return self;
}

<* The number of output sockets, evenly spaced along the node's edge (Rust: `LayoutNode::outputs`). *>
fn LayoutNode LayoutNode.outputs(self, sz count)
{
	self.outputs_ = { EVENLY_SPACED, count, {} };
	return self;
}

<*
 Explicit input socket offsets along the cross axis (`y` for horizontal flows, `x` for vertical), relative to the
 node's top-left corner (Rust: `LayoutNode::input_offsets`).

 Non-finite offsets anchor at the node's cross-axis centre. The slice is borrowed: it must outlive the layout call.
*>
fn LayoutNode LayoutNode.input_offsets(self, float[] offsets)
{
	self.inputs_ = { EXPLICIT, offsets.len, offsets };
	return self;
}

<*
 Explicit output socket offsets along the cross axis (`y` for horizontal flows, `x` for vertical), relative to the
 node's top-left corner (Rust: `LayoutNode::output_offsets`).

 Non-finite offsets anchor at the node's cross-axis centre. The slice is borrowed: it must outlive the layout call.
*>
fn LayoutNode LayoutNode.output_offsets(self, float[] offsets)
{
	self.outputs_ = { EXPLICIT, offsets.len, offsets };
	return self;
}

<*
 Override the flow direction for this node alone (Rust: `LayoutNode::flow`).

 Nodes connected only to others of the same effective flow are laid out together in that flow; edges joining nodes of
 different flows do not bind them into one cluster, and the clusters are instead arranged along the outer direction
 (`LayoutParams.flow`). Defaults to the params' flow.
*>
fn LayoutNode LayoutNode.flow(self, egui::Direction flow)
{
	self.has_flow = true;
	self.flow_ = flow;
	return self;
}

<* Parameters controlling `layout` (Rust: `LayoutParams`). Build with `layout_params::new(flow)`. *>
struct LayoutParams
{
	<* The direction in which edges should flow. *>
	egui::Direction flow;
	<* The gap between adjacent layers along the flow direction. *>
	float layer_gap_;
	<* The gap between adjacent nodes within a layer. *>
	float node_gap_;
	<* The gap between disconnected components of the graph. *>
	float component_gap_;
	<*
	 Whether the layout accounts for the socket each edge connects to.

	 When `false`, sockets are ignored: every edge anchors at its nodes' cross-axis centres and socket order plays no
	 part in crossing minimisation, matching classic node-size-only layered layouts. Defaults to `true`.
	*>
	bool socket_aware_;
	<*
	 Whether node placement favours straight edges.

	 When `true`, a node lines up with one of the sockets it connects to rather than with the midpoint between two, and
	 a last pass moves nodes to where more edges run straight. Layer order and node gaps hold either way, so edges
	 cross no more often and nodes never overlap. Defaults to `false`.
	*>
	bool straighten_edges_;
}

<* Set the gap between adjacent layers along the flow direction (Rust: `LayoutParams::layer_gap`). *>
fn LayoutParams LayoutParams.layer_gap(self, float gap)
{
	self.layer_gap_ = gap;
	return self;
}

<* Set the gap between adjacent nodes within a layer (Rust: `LayoutParams::node_gap`). *>
fn LayoutParams LayoutParams.node_gap(self, float gap)
{
	self.node_gap_ = gap;
	return self;
}

<* Set the gap between disconnected components of the graph (Rust: `LayoutParams::component_gap`). *>
fn LayoutParams LayoutParams.component_gap(self, float gap)
{
	self.component_gap_ = gap;
	return self;
}

<* Set whether the layout accounts for the socket each edge connects to (Rust: `LayoutParams::socket_aware`). *>
fn LayoutParams LayoutParams.socket_aware(self, bool socket_aware)
{
	self.socket_aware_ = socket_aware;
	return self;
}

<* Set whether node placement favours straight edges (Rust: `LayoutParams::straighten_edges`). *>
fn LayoutParams LayoutParams.straighten_edges(self, bool straighten)
{
	self.straighten_edges_ = straighten;
	return self;
}

<*
 An edge, identified by its `(node, output socket)` -> `(node, input socket)` pair (Rust:
 `((NodeId, OutputIx), (NodeId, InputIx))`, as taken by `Edge::new` and the layout functions).
*>
struct EdgeKey
{
	NodeId a;
	OutputIx output;
	NodeId b;
	InputIx input;
}

fn uint EdgeKey.hash(self)
{
	ulong h = (ulong)self.a * 0x9E3779B97F4A7C15;
	h ^= (ulong)self.output + 0x632BE59BD9B4E019 + (h << 6) + (h >> 2);
	h ^= (ulong)self.b + 0x9E3779B97F4A7C15 + (h << 6) + (h >> 2);
	h ^= (ulong)self.input + 0x632BE59BD9B4E019 + (h << 6) + (h >> 2);
	return (uint)(h ^ (h >> 32));
}

fn bool EdgeKey.equals(self, EdgeKey other) @operator(==)
	=> self.a == other.a && self.output == other.output && self.b == other.b && self.input == other.input;

<* `(a, output) -> (b, input)` (Rust: the `((a, output), (b, input))` tuple). *>
fn EdgeKey edge_key(NodeId a, OutputIx output, NodeId b, InputIx input) => { a, output, b, input };

<* A node and its layout input (Rust: `(NodeId, LayoutNode)`). *>
struct LayoutEntry
{
	NodeId id;
	LayoutNode node;
}

<* A node at its current top-left position, for `route_edges` (Rust: `(NodeId, egui::Pos2, LayoutNode)`). *>
struct PlacedNode
{
	NodeId id;
	Pos2 pos;
	LayoutNode node;
}

<* A node and its size, for `layout_from_sizes` (Rust: `(NodeId, egui::Vec2)`). *>
struct NodeSize
{
	NodeId id;
	Vec2 size;
}

<* A node-level edge, for `layout_from_sizes` (Rust: `(NodeId, NodeId)`). *>
struct NodePair
{
	NodeId a;
	NodeId b;
}

alias RouteMap = HashMap{EdgeKey, List{Pos2[]}};
alias IndexList @private = List{sz};

<*
 Corridor waypoints for edges, produced by `layout_routed` or `route_edges` (Rust: `EdgeRoutes`).

 A route exists only for an edge whose direct socket-to-socket curve could overlap a node; all other edges look best
 as plain curves.

 Routes are tied to the node positions they were produced against: once nodes move away from them, recompute (or
 discard) the routes rather than threading edges through outdated corridors.

 Owns its memory (from the allocator it was made with); release it with `free`. A zeroed `EdgeRoutes` is empty
 (Rust: `EdgeRoutes::default()`).
*>
struct EdgeRoutes
{
	RouteMap routes;
	Allocator allocator;
}

<* Start an empty set of routes using `allocator`. *>
fn void EdgeRoutes.init(&self, Allocator allocator)
{
	self.allocator = allocator;
	self.routes.init(allocator);
}

<* Release the routes. *>
fn void EdgeRoutes.free(&self)
{
	if (!self.allocator) return;
	self.routes.@each(; EdgeKey key, List{Pos2[]} list)
	{
		foreach (r : list) alloc::free(self.allocator, r);
		list.free();
	};
	self.routes.free();
	*self = {};
}

fn void EdgeRoutes.push(&self, EdgeKey key, Pos2[] waypoints)
{
	Pos2[] copy = alloc::new_array(self.allocator, Pos2, waypoints.len);
	copy[..] = waypoints[..];
	List{Pos2[]}* list = self.routes.get_ref(key) ?? null;
	if (!list)
	{
		List{Pos2[]} l;
		l.init(self.allocator);
		self.routes.set(key, l);
		list = self.routes.get_ref(key)!!;
	}
	list.push(copy);
}

<*
 The corridor waypoints for the given edge, ordered from the output socket toward the input socket, in the same
 coordinate space as the accompanying `Layout` (Rust: `EdgeRoutes::route`).

 `occurrence` distinguishes multiple edges connecting the same pair of sockets; pass `0` for the first (or only) such
 edge.

 Fails with `NOT_FOUND` (Rust: `None`) when the edge needs no routing or is unknown.
*>
fn Pos2[]? EdgeRoutes.route(&self, EdgeKey edge, sz occurrence = 0)
{
	if (!self.allocator) return NOT_FOUND~;
	List{Pos2[]}* list = self.routes.get_ref(edge)!;
	if (occurrence >= list.len()) return NOT_FOUND~;
	return (*list)[occurrence];
}

<* The number of routed edges (Rust: `EdgeRoutes::len`). *>
fn sz EdgeRoutes.len(&self)
{
	if (!self.allocator) return 0;
	sz n = 0;
	self.routes.@each(; EdgeKey key, List{Pos2[]} list)
	{
		n += list.len();
	};
	return n;
}

<* Whether no edges required routing (Rust: `EdgeRoutes::is_empty`). *>
fn bool EdgeRoutes.is_empty(&self) => !self.allocator || self.routes.is_empty();

<* Whether both hold the same routes (Rust: `#[derive(PartialEq)]`). *>
fn bool EdgeRoutes.equals(&self, EdgeRoutes* other)
{
	if (self.len() != other.len()) return false;
	if (self.is_empty()) return true;
	foreach (key : self.routes.keys(tmem))
	{
		List{Pos2[]}* list = self.routes.get_ref(key)!!;
		List{Pos2[]}*? o = other.routes.get_ref(key);
		if (catch o) return false;
		if (o.len() != list.len()) return false;
		foreach (i, r : *list)
		{
			Pos2[] r2 = (*o)[i];
			if (r.len != r2.len) return false;
			foreach (j, p : r)
			{
				if (p != r2[j]) return false;
			}
		}
	}
	return true;
}

<* Whether two layouts hold the same positions (Rust: `HashMap`'s `PartialEq` for `Layout`). *>
fn bool layout_eq(Layout* a, Layout* b)
{
	if (a.len() != b.len()) return false;
	bool eq = true;
	a.@each(; NodeId id, Pos2 pos)
	{
		Pos2? p = b.get(id);
		if (catch p)
		{
			eq = false;
		}
		else if (p != pos)
		{
			eq = false;
		}
	};
	return eq;
}

<* A layout and its corridor routes, as returned by `layout_routed` (Rust: `(Layout, EdgeRoutes)`). *>
struct RoutedLayout
{
	Layout layout;
	EdgeRoutes routes;
}

<* Release the layout and the routes. *>
fn void RoutedLayout.free(&self)
{
	self.layout.free();
	self.routes.free();
}

<* Whether both are the same layout with the same routes (Rust: the tuple's `PartialEq`). *>
fn bool RoutedLayout.equals(&self, RoutedLayout* other) => layout_eq(&self.layout, &other.layout) && self.routes.equals(&other.routes);

<*
 Construct a layout for a directed graph from its nodes' sizes and socket layouts and the socket-level connections
 between them (Rust: `layout`).

 Edges are identified by `(node, output socket)` -> `(node, input socket)` pairs, matching `edge::new`. Socket indices
 without a known offset anchor at the node's cross-axis centre. Edges referencing unknown nodes and self-loops are
 ignored; when a node id occurs more than once, the last occurrence wins.

 Returns a `Layout` with the position of each node's top-left corner, with the bounding box of the laid-out graph
 centred around the origin. The same input always produces the same layout.
*>
fn Layout layout(Allocator allocator, LayoutEntry[] nodes, EdgeKey[] edges, LayoutParams params)
{
	RoutedLayout r = layout_routed(allocator, nodes, edges, params);
	r.routes.free();
	return r.layout;
}

<* A node after deduplication, in id order. *>
struct SortedNode @private
{
	NodeId id;
	LayoutNode node;
	Pos2 pos;
	sz order;
}

<* Sort by id, keeping the last occurrence of each id (Rust: collecting into a `BTreeMap`). *>
fn SortedNode[] sort_nodes(SortedNode[] nodes) @private
{
	mergesort(nodes, fn int(SortedNode a, SortedNode b) {
		if (a.id != b.id) return a.id < b.id ? -1 : 1;
		return a.order < b.order ? -1 : (a.order > b.order ? 1 : 0);
	});
	sz n = 0;
	foreach (node : nodes)
	{
		if (n > 0 && nodes[n - 1].id == node.id)
		{
			nodes[n - 1] = node;
			continue;
		}
		nodes[n++] = node;
	}
	return nodes[:n];
}

fn sz? index_of(SortedNode[] nodes, NodeId id) @private
{
	sz lo = 0;
	sz hi = nodes.len;
	while (lo < hi)
	{
		sz mid = (lo + hi) / 2;
		if (nodes[mid].id == id) return mid;
		if (nodes[mid].id < id)
		{
			lo = mid + 1;
		}
		else
		{
			hi = mid;
		}
	}
	return NOT_FOUND~;
}

<* Sanitise the edges against the sorted nodes; their order must not affect the result. *>
fn CEdge[] sanitize_edges(SortedNode[] nodes, EdgeKey[] edges) @private
{
	List{CEdge} out;
	out.init(tmem);
	foreach (e : edges)
	{
		sz? src = index_of(nodes, e.a);
		sz? dst = index_of(nodes, e.b);
		if (catch src) continue;
		if (catch dst) continue;
		if (src == dst) continue;
		out.push({ src, e.output, dst, e.input });
	}
	CEdge[] cedges = out.array_view();
	mergesort(cedges, fn int(CEdge a, CEdge b) {
		if (a.src != b.src) return a.src < b.src ? -1 : 1;
		if (a.dst != b.dst) return a.dst < b.dst ? -1 : 1;
		if (a.src_socket != b.src_socket) return a.src_socket < b.src_socket ? -1 : 1;
		if (a.dst_socket != b.dst_socket) return a.dst_socket < b.dst_socket ? -1 : 1;
		return 0;
	});
	return cedges;
}

<*
 Like `layout`, but also returns corridor waypoints for the edges that span multiple layers and whose direct curves
 could otherwise overlap nodes (Rust: `layout_routed`).

 Pass each edge's route to `Edge.waypoints` to thread its curve through the corridors reserved by the layout. Routes
 share the returned `Layout`'s coordinate space.
*>
fn RoutedLayout layout_routed(Allocator allocator, LayoutEntry[] nodes_in, EdgeKey[] edges, LayoutParams params)
{
	// Canonicalise the nodes in a deterministic order, each by its own flow.
	SortedNode[] nodes = mem::temp_array(SortedNode, nodes_in.len);
	foreach (i, n : nodes_in) nodes[i] = { n.id, n.node, pos2::ZERO, i };
	nodes = sort_nodes(nodes);
	sz count = nodes.len;
	egui::Direction[] node_flow = mem::temp_array(egui::Direction, count);
	Vec2[] size_screen = mem::temp_array(Vec2, count);
	float[] size_main = mem::temp_array(float, count);
	float[] size_cross = mem::temp_array(float, count);
	float[][] in_anchors = mem::temp_array(float[], count);
	float[][] out_anchors = mem::temp_array(float[], count);
	foreach (i, &n : nodes)
	{
		egui::Direction flow = n.node.has_flow ? n.node.flow_ : params.flow;
		Vec2 size = sanitize_size(n.node.size);
		MainCross mc = canonical_size(flow, size);
		node_flow[i] = flow;
		size_screen[i] = size;
		size_main[i] = mc.x;
		size_cross[i] = mc.y;
		// Empty anchor sets make every socket fall back to the cross-axis centre.
		if (params.socket_aware_)
		{
			in_anchors[i] = resolve_anchors(n.node.inputs_, mc.y, n.node.socket_padding_);
			out_anchors[i] = resolve_anchors(n.node.outputs_, mc.y, n.node.socket_padding_);
		}
	}

	CEdge[] cedges = sanitize_edges(nodes, edges);

	// Split into clusters: weakly-connected components that share a flow. An edge joining two flows never unions its
	// endpoints, so every cluster has a single, well-defined flow (proven by induction over the unions).
	sz[] parent = mem::temp_array(sz, count);
	foreach (i, &p : parent) *p = i;
	foreach (e : cedges)
	{
		if (node_flow[e.src] != node_flow[e.dst]) continue;
		sz ra = uf_find(parent, e.src);
		sz rb = uf_find(parent, e.dst);
		if (ra != rb) parent[math::max(ra, rb)] = math::min(ra, rb);
	}
	// Clusters in order of their root (Rust: `BTreeMap<usize, Vec<usize>>`); roots are the smallest member index.
	sz[] cluster_of_root = mem::temp_array(sz, count);
	sz[] local_of = mem::temp_array(sz, count);
	List{IndexList} members_by_cluster;
	members_by_cluster.init(tmem);
	sz[] roots_sorted = mem::temp_array(sz, count);
	sz num_clusters = 0;
	for (sz v = 0; v < count; v++)
	{
		sz root = uf_find(parent, v);
		if (root == v)
		{
			// A root is its cluster's smallest index, so clusters are numbered in root order.
			cluster_of_root[v] = num_clusters;
			roots_sorted[num_clusters++] = v;
			List{sz} l;
			l.init(tmem);
			members_by_cluster.push(l);
		}
	}
	sz[] cluster_of = mem::temp_array(sz, count);
	for (sz v = 0; v < count; v++)
	{
		sz c = cluster_of_root[uf_find(parent, v)];
		cluster_of[v] = c;
		List{sz}* members = &members_by_cluster[c];
		local_of[v] = members.len();
		members.push(v);
	}
	// When ignoring sockets, collapse the socket indices fed to the layout pipeline so all of a node's edges share one
	// centre port; `cedges` keeps the originals for route keys.
	List{CEdge}[] local_edges = mem::temp_array(List{CEdge}, num_clusters);
	List{sz}[] local_edge_ixs = mem::temp_array(List{sz}, num_clusters);
	foreach (e, edge : cedges)
	{
		sz c = cluster_of[edge.src];
		// Cut edges join different clusters; they carry no corridor and are positioned by the outer arrangement, not
		// any single cluster.
		if (c != cluster_of[edge.dst]) continue;
		local_edges[c].push({
			local_of[edge.src],
			params.socket_aware_ ? edge.src_socket : 0,
			local_of[edge.dst],
			params.socket_aware_ ? edge.dst_socket : 0,
		});
		local_edge_ixs[c].push(e);
	}

	// Lay out each cluster independently in canonical space.
	Placed[] placed = mem::temp_array(Placed, num_clusters);
	for (sz c = 0; c < num_clusters; c++)
	{
		sz[] members = members_by_cluster[c].array_view();
		CGraph cg = {
			.size_main = mem::temp_array(float, members.len),
			.size_cross = mem::temp_array(float, members.len),
			.in_anchors = mem::temp_array(float[], members.len),
			.out_anchors = mem::temp_array(float[], members.len),
			.edges = local_edges[c].array_view(),
		};
		foreach (i, v : members)
		{
			cg.size_main[i] = size_main[v];
			cg.size_cross[i] = size_cross[v];
			cg.in_anchors[i] = in_anchors[v];
			cg.out_anchors[i] = out_anchors[v];
		}
		placed[c] = layout_connected(&cg, &params);
		placed[c].members = members;
		placed[c].flow = node_flow[members[0]];
		placed[c].edge_ixs = local_edge_ixs[c].array_view();
	}

	// Arrange the clusters in screen space. A single shared flow keeps the historical cross-axis packing (preserving
	// its mirror and transpose symmetries; with one flow there are no cross-cluster edges). Mixed flows are arranged
	// by an outer pass that gives each cluster its own orientation, so canonical cross axes never collide in screen
	// space.
	bool single_flow = true;
	foreach (f : node_flow)
	{
		if (f != node_flow[0]) single_flow = false;
	}
	Pos2[] tls = mem::temp_array(Pos2, count);
	Pos2[][] edge_waypoints = mem::temp_array(Pos2[], cedges.len);
	if (single_flow)
	{
		arrange_packed(placed, &params, size_screen, tls, edge_waypoints);
	}
	else
	{
		arrange_mixed(placed, &params, size_screen, cluster_of, cedges, tls, edge_waypoints);
	}

	// Centre the overall bounding box around the origin.
	Pos2 min = { float::inf, float::inf };
	Pos2 max = { -float::inf, -float::inf };
	foreach (i, tl : tls)
	{
		min = math::min(min, tl);
		max = math::max(max, tl + size_screen[i]);
	}
	Vec2 center_shift = tls.len == 0 ? vec2::ZERO : (min + max) * 0.5f;
	foreach (&tl : tls) *tl -= center_shift;
	foreach (route : edge_waypoints)
	{
		foreach (&wp : route) *wp -= center_shift;
	}

	// Keep only the routes whose edges actually need them.
	Rect[] rects = mem::temp_array(Rect, count);
	foreach (i, tl : tls) rects[i] = rect::from_min_size(tl, size_screen[i]);
	RoutedLayout out;
	out.routes.init(allocator);
	foreach (e, &edge : cedges)
	{
		Pos2[] waypoints = edge_waypoints[e];
		if (waypoints.len == 0) continue;
		// Cut edges (between clusters) reserve no corridor and were skipped above; an intra-cluster edge's endpoints
		// share their cluster's flow.
		egui::Direction flow = node_flow[edge.src];
		float a_anchor = sugiyama::anchor(out_anchors[edge.src], edge.src_socket);
		float b_anchor = sugiyama::anchor(in_anchors[edge.dst], edge.dst_socket);
		Pos2 a = anchored_socket_pos(flow, rects[edge.src], false, a_anchor);
		Pos2 b = anchored_socket_pos(flow, rects[edge.dst], true, b_anchor);
		if (direct_curve_clear(flow, &params, rects, edge, a, b)) continue;
		out.routes.push({ nodes[edge.src].id, edge.src_socket, nodes[edge.dst].id, edge.dst_socket }, waypoints);
	}

	out.layout.init(allocator, capacity: math::max(count, (sz)16));
	foreach (i, &n : nodes) out.layout.set(n.id, tls[i]);
	return out;
}

<*
 Construct a layout from node sizes alone (Rust: `layout_from_sizes`).

 A convenience over `layout` for graphs without socket information: every edge anchors at its nodes' cross-axis
 centres.
*>
fn Layout layout_from_sizes(Allocator allocator, NodeSize[] nodes, NodePair[] edges, egui::Direction flow)
{
	LayoutEntry[] entries = mem::temp_array(LayoutEntry, nodes.len);
	foreach (i, n : nodes) entries[i] = { n.id, layout_node::new(n.size) };
	EdgeKey[] keys = mem::temp_array(EdgeKey, edges.len);
	foreach (i, e : edges) keys[i] = { e.a, 0, e.b, 0 };
	return layout(allocator, entries, keys, layout_params::new(flow));
}

<*
 Lay out a single weakly-connected component in canonical space, returning the `(main, cross)` centre of each node, the
 corridor waypoints of each edge (ordered from its output end to its input end), and the component bounds (in a
 `Placed`, whose `members`, `flow` and `edge_ixs` the caller fills in).
*>
fn Placed layout_connected(CGraph* cg, LayoutParams* params) @private
{
	sz n = cg.size_main.len;
	IxPair[] pairs = mem::temp_array(IxPair, cg.edges.len);
	foreach (i, e : cg.edges) pairs[i] = { e.src, e.dst };
	bool[] reversed = sugiyama::break_cycles(n, pairs);
	IxPair[] oriented = mem::temp_array(IxPair, pairs.len);
	foreach (i, p : pairs) oriented[i] = reversed[i] ? { p.dst, p.src } : p;
	sz[] layer = sugiyama::assign_layers(n, oriented);
	ProperGraph pg = sugiyama::build_proper(cg, reversed, layer);
	sugiyama::minimize_crossings(&pg);

	// Dummy vertices occupy no space.
	sz num_v = pg.pos.len;
	float[] size_main_all = mem::temp_array(float, num_v);
	float[] size_cross_all = mem::temp_array(float, num_v);
	size_main_all[:n] = cg.size_main[..];
	size_cross_all[:n] = cg.size_cross[..];
	float[] cross = sugiyama::assign_cross(&pg, size_cross_all, params.node_gap_, params.straighten_edges_);
	float[] main = sugiyama::assign_main(&pg, size_main_all, params.layer_gap_);

	Placed p;
	p.centers = mem::temp_array(MainCross, n);
	for (sz v = 0; v < n; v++) p.centers[v] = { main[v], cross[v] };
	// The dummy chains become corridor waypoints; reversed edges run their chain from the input end, so flip them to
	// output-to-input order.
	p.routes = mem::temp_array(MainCross[], pg.edge_dummies.len);
	foreach (e, dummies : pg.edge_dummies)
	{
		MainCross[] route = mem::temp_array(MainCross, dummies.len);
		foreach (i, d : dummies)
		{
			sz at = reversed[e] ? dummies.len - 1 - i : i;
			route[at] = { main[d], cross[d] };
		}
		p.routes[e] = route;
	}

	Bounds bounds = { float::inf, -float::inf, float::inf, -float::inf };
	foreach (v, c : p.centers)
	{
		bounds.min_main = f32_min(bounds.min_main, c.x - cg.size_main[v] * 0.5f);
		bounds.max_main = f32_max(bounds.max_main, c.x + cg.size_main[v] * 0.5f);
		bounds.min_cross = f32_min(bounds.min_cross, c.y - cg.size_cross[v] * 0.5f);
		bounds.max_cross = f32_max(bounds.max_cross, c.y + cg.size_cross[v] * 0.5f);
	}
	// Corridors claim space too, keeping them clear of neighbouring components when packing.
	float half_corridor = params.node_gap_ * 0.5f;
	foreach (route : p.routes)
	{
		foreach (c : route)
		{
			bounds.min_main = f32_min(bounds.min_main, c.x);
			bounds.max_main = f32_max(bounds.max_main, c.x);
			bounds.min_cross = f32_min(bounds.min_cross, c.y - half_corridor);
			bounds.max_cross = f32_max(bounds.max_cross, c.y + half_corridor);
		}
	}
	p.bounds = bounds;
	return p;
}

fn bool is_horizontal(egui::Direction flow) @private => flow == LEFT_TO_RIGHT || flow == RIGHT_TO_LEFT;

<*
 Split a node's screen size into canonical `(main, cross)` extents for the given flow: the main axis runs along the
 flow, the cross axis across it.
*>
fn MainCross canonical_size(egui::Direction flow, Vec2 size) @private => is_horizontal(flow) ? { size.x, size.y } : { size.y, size.x };

<* Map a canonical `(main, cross)` point back to screen space for `flow`, after shifting the cluster's bounds by `main_shift`/`cross_shift`. *>
fn Pos2 to_screen(egui::Direction flow, float main_shift, float cross_shift, MainCross mc) @private
{
	float main = mc.x + main_shift;
	float cross = mc.y + cross_shift;
	if (flow == RIGHT_TO_LEFT || flow == BOTTOM_UP) main = -main;
	return is_horizontal(flow) ? { main, cross } : { cross, main };
}

<* The screen-space bounding box covering every rect and point. *>
fn Rect screen_bounds(Rect[] rects, Pos2[] points) @private
{
	Pos2 min = { float::inf, float::inf };
	Pos2 max = { -float::inf, -float::inf };
	foreach (r : rects)
	{
		min = math::min(min, r.min);
		max = math::max(max, r.max);
	}
	foreach (p : points)
	{
		min = math::min(min, p);
		max = math::max(max, p);
	}
	return rect::from_min_max(min, max);
}

fn int placed_cmp(Placed a, Placed b) @private
{
	int c = total_cmp(b.bounds.main_extent(), a.bounds.main_extent());
	if (c != 0) return c;
	c = total_cmp(b.bounds.cross_extent(), a.bounds.cross_extent());
	if (c != 0) return c;
	return a.members[0] < b.members[0] ? -1 : (a.members[0] > b.members[0] ? 1 : 0);
}

<*
 Pack clusters that all share one flow along the cross axis, largest first, writing each node's screen top-left and
 each edge's screen waypoints.

 With a single flow every cluster maps its canonical cross axis onto the same screen axis, so a shared cross cursor
 stacks them without overlap and reproduces the historical single-flow layout.
*>
fn void arrange_packed(Placed[] placed, LayoutParams* params, Vec2[] size_screen, Pos2[] tls, Pos2[][] edge_waypoints) @private
{
	mergesort(placed, &placed_cmp);
	float cross_cursor = 0.0f;
	foreach (&p : placed)
	{
		float main_shift = -p.bounds.min_main;
		float cross_shift = cross_cursor - p.bounds.min_cross;
		foreach (i, global : p.members)
		{
			tls[global] = to_screen(p.flow, main_shift, cross_shift, p.centers[i]) - size_screen[global] * 0.5f;
		}
		foreach (i, e : p.edge_ixs)
		{
			MainCross[] route = p.routes[i];
			Pos2[] out = mem::temp_array(Pos2, route.len);
			foreach (j, wp : route) out[j] = to_screen(p.flow, main_shift, cross_shift, wp);
			edge_waypoints[e] = out;
		}
		cross_cursor += p.bounds.cross_extent() + params.component_gap_;
	}
}

<* A cluster laid out into a local screen frame, its bounding box min at the origin, ready to be positioned by the outer arrangement. *>
struct ClusterFrame @private
{
	<* Screen top-left of each member, relative to the cluster's bbox min. *>
	Pos2[] member_tls;
	<* Screen waypoints of each cluster edge, relative to the bbox min. *>
	Pos2[][] routes;
	<* The cluster's screen-space bounding box size. *>
	Vec2 size;
}

<* Place each cluster into a local screen frame using its own flow. *>
fn ClusterFrame[] cluster_frames(Placed[] placed, Vec2[] size_screen) @private
{
	ClusterFrame[] frames = mem::temp_array(ClusterFrame, placed.len);
	foreach (c, &p : placed)
	{
		float main_shift = -p.bounds.min_main;
		float cross_shift = -p.bounds.min_cross;
		Pos2[] member_tls = mem::temp_array(Pos2, p.members.len);
		Rect[] rects = mem::temp_array(Rect, p.members.len);
		foreach (i, g : p.members)
		{
			member_tls[i] = to_screen(p.flow, main_shift, cross_shift, p.centers[i]) - size_screen[g] * 0.5f;
			rects[i] = rect::from_min_size(member_tls[i], size_screen[g]);
		}
		Pos2[][] routes = mem::temp_array(Pos2[], p.routes.len);
		List{Pos2} route_pts;
		route_pts.init(tmem);
		foreach (i, r : p.routes)
		{
			routes[i] = mem::temp_array(Pos2, r.len);
			foreach (j, wp : r)
			{
				routes[i][j] = to_screen(p.flow, main_shift, cross_shift, wp);
				route_pts.push(routes[i][j]);
			}
		}
		Rect bbox = screen_bounds(rects, route_pts.array_view());
		Vec2 shift = bbox.min;
		foreach (&tl : member_tls) *tl -= shift;
		foreach (r : routes)
		{
			foreach (&wp : r) *wp -= shift;
		}
		frames[c] = { member_tls, routes, bbox.size() };
	}
	return frames;
}

<*
 Arrange clusters of differing flows. Each cluster is laid out in its own flow, then the clusters' screen bounding
 boxes are positioned by an outer layout over the edges that cross cluster boundaries, and the members translated into
 place.
*>
fn void arrange_mixed(Placed[] placed, LayoutParams* params, Vec2[] size_screen, sz[] cluster_of, CEdge[] cedges,
	Pos2[] tls, Pos2[][] edge_waypoints) @private
{
	ClusterFrame[] frames = cluster_frames(placed, size_screen);

	// Position the cluster boxes with a meta-graph: one node per cluster, sized by its screen bounding box, joined by
	// the cut edges (deduplicated, keeping their direction). The outer flow is the params' flow. The meta-graph is
	// single-flow, so this never recurses back into this branch.
	LayoutEntry[] meta_nodes = mem::temp_array(LayoutEntry, frames.len);
	foreach (c, f : frames) meta_nodes[c] = { node_id::from_u64((ulong)c), layout_node::new(f.size) };
	List{IxPair} meta_pairs;
	meta_pairs.init(tmem);
	foreach (e : cedges)
	{
		sz src = cluster_of[e.src];
		sz dst = cluster_of[e.dst];
		if (src != dst) meta_pairs.push({ src, dst });
	}
	IxPair[] pairs = meta_pairs.array_view();
	mergesort(pairs, fn int(IxPair a, IxPair b) {
		if (a.src != b.src) return a.src < b.src ? -1 : 1;
		return a.dst < b.dst ? -1 : (a.dst > b.dst ? 1 : 0);
	});
	List{EdgeKey} meta_edges;
	meta_edges.init(tmem);
	foreach (i, p : pairs)
	{
		if (i > 0 && pairs[i - 1].src == p.src && pairs[i - 1].dst == p.dst) continue;
		meta_edges.push({ node_id::from_u64((ulong)p.src), 0, node_id::from_u64((ulong)p.dst), 0 });
	}
	LayoutParams meta_params = *params;
	meta_params.socket_aware_ = false;
	Layout meta = layout(tmem, meta_nodes, meta_edges.array_view(), meta_params);

	// Each cluster fills its meta node's rect, so its bbox min lands on the meta node's top-left.
	foreach (c, &p : placed)
	{
		Vec2 offset = meta.get(node_id::from_u64((ulong)c))!!;
		foreach (i, g : p.members) tls[g] = frames[c].member_tls[i] + offset;
		foreach (i, e : p.edge_ixs)
		{
			Pos2[] route = frames[c].routes[i];
			Pos2[] out = mem::temp_array(Pos2, route.len);
			foreach (j, wp : route) out[j] = wp + offset;
			edge_waypoints[e] = out;
		}
	}
}

<* The screen-space position of a node's socket given its final rect and the socket's cross-axis anchor offset from the node centre. *>
fn Pos2 anchored_socket_pos(egui::Direction flow, Rect rect, bool is_input, float anchor) @private
{
	float cross_center = is_horizontal(flow) ? rect.center().y : rect.center().x;
	return socket_pos(flow, rect, is_input, cross_center + anchor);
}

<* The screen-space unit vector along the flow direction. *>
fn Vec2 flow_vec(egui::Direction flow) @private
{
	switch (flow)
	{
		case LEFT_TO_RIGHT: return { 1, 0 };
		case RIGHT_TO_LEFT: return { -1, 0 };
		case TOP_DOWN: return { 0, 1 };
		case BOTTOM_UP: return { 0, -1 };
	}
}

<*
 Whether the direct socket-to-socket curve between `a` and `b` is guaranteed to clear every node other than `edge`'s
 own endpoints, making a corridor route unnecessary.

 The direct cubic's control points extend from the sockets along their normals by at most half the socket distance,
 so the curve is bounded by the hull of the sockets and the strongest possible control points.
*>
fn bool direct_curve_clear(egui::Direction flow, LayoutParams* params, Rect[] rects, CEdge* edge, Pos2 a, Pos2 b) @private
{
	Vec2 f = flow_vec(flow);
	float ctrl_len = a.distance(b) * cubic::MAX_CURVATURE_FACTOR;
	Rect hull = rect::from_two_pos(a, b);
	hull.extend_with(a + f * ctrl_len);
	hull.extend_with(b - f * ctrl_len);
	float clearance = params.node_gap_ * 0.25f;
	foreach (n, r : rects)
	{
		if (n == edge.src || n == edge.dst) continue;
		if (hull.intersects(r.expand(clearance))) return false;
	}
	return true;
}

<* Cross-axis socket anchor offsets relative to the node's centre (tmem). *>
fn float[] resolve_anchors(LayoutSockets sockets, float cross_len, float socket_padding) @private
{
	float padding = math::is_finite(socket_padding) ? socket_padding : 0.0f;
	float center = cross_len * 0.5f;
	switch (sockets.kind)
	{
		case EVENLY_SPACED:
			float[] out = evenly_spaced_cross_offsets(sockets.count, cross_len, padding, tmem);
			foreach (&o : out) *o -= center;
			return out;
		case EXPLICIT:
			float[] out = mem::temp_array(float, sockets.offsets.len);
			foreach (i, o : sockets.offsets) out[i] = math::is_finite(o) ? o - center : 0.0f;
			return out;
	}
}

fn Vec2 sanitize_size(Vec2 size) @private
{
	return { math::is_finite(size.x) ? f32_max(size.x, 0.0f) : 0.0f, math::is_finite(size.y) ? f32_max(size.y, 0.0f) : 0.0f };
}

fn Pos2 sanitize_pos(Pos2 pos) @private
{
	return { math::is_finite(pos.x) ? pos.x : 0.0f, math::is_finite(pos.y) ? pos.y : 0.0f };
}

<* The root of `v`, with path compression. *>
fn sz uf_find(sz[] parent, sz v) @private
{
	sz root = v;
	while (parent[root] != root) root = parent[root];
	sz cur = v;
	while (parent[cur] != root)
	{
		sz next = parent[cur];
		parent[cur] = root;
		cur = next;
	}
	return root;
}

<* Bound on recursive detours per edge; deeper blockages give up rather than zig-zag indefinitely. *>
const sz ROUTE_MAX_DEPTH @private = 6;

<*
 Compute corridor waypoints for edges against nodes at their *current* positions, without performing any layout
 (Rust: `route_edges`).

 A greedy, best-effort router for manually arranged graphs: each edge's direct socket-to-socket line is recursively
 detoured around the nearest node it would cross. Unlike `layout_routed`, no space is reserved for the detours, so
 quality degrades in dense arrangements - a detour clears the node it dodges, but may pass close to others.

 `nodes` pairs each node's current top-left position with the same socket description `layout` takes; `params`
 provides the flow direction and `node_gap` (used as the detour clearance). Edges referencing unknown nodes and
 self-loops are ignored, as in `layout`.

 Routing assumes a single flow: every node and edge is dodged along `params.flow`, so per-node `LayoutNode.flow`
 overrides are ignored here. Mixed-flow graphs are best laid out and routed by `layout_routed`.
*>
fn EdgeRoutes route_edges(Allocator allocator, PlacedNode[] nodes_in, EdgeKey[] edges, LayoutParams params)
{
	bool horizontal = is_horizontal(params.flow);
	// Canonicalise the nodes in a deterministic order.
	SortedNode[] nodes = mem::temp_array(SortedNode, nodes_in.len);
	foreach (i, n : nodes_in) nodes[i] = { n.id, n.node, n.pos, i };
	nodes = sort_nodes(nodes);
	Rect[] rects = mem::temp_array(Rect, nodes.len);
	float[][] in_anchors = mem::temp_array(float[], nodes.len);
	float[][] out_anchors = mem::temp_array(float[], nodes.len);
	foreach (i, &n : nodes)
	{
		Vec2 size = sanitize_size(n.node.size);
		Pos2 pos = sanitize_pos(n.pos);
		float cross = horizontal ? size.y : size.x;
		rects[i] = rect::from_min_size(pos, size);
		in_anchors[i] = resolve_anchors(n.node.inputs_, cross, n.node.socket_padding_);
		out_anchors[i] = resolve_anchors(n.node.outputs_, cross, n.node.socket_padding_);
	}

	CEdge[] cedges = sanitize_edges(nodes, edges);
	float clearance = params.node_gap_ * 0.5f;
	EdgeRoutes routes;
	routes.init(allocator);
	foreach (&edge : cedges)
	{
		float a_anchor = sugiyama::anchor(out_anchors[edge.src], edge.src_socket);
		float b_anchor = sugiyama::anchor(in_anchors[edge.dst], edge.dst_socket);
		Pos2 a = anchored_socket_pos(params.flow, rects[edge.src], false, a_anchor);
		Pos2 b = anchored_socket_pos(params.flow, rects[edge.dst], true, b_anchor);
		List{Pos2} waypoints;
		waypoints.init(tmem);
		sugiyama::dodge(rects, edge.src, edge.dst, horizontal, clearance, a, b, ROUTE_MAX_DEPTH, &waypoints);
		if (waypoints.is_empty()) continue;
		routes.push({ nodes[edge.src].id, edge.src_socket, nodes[edge.dst].id, edge.dst_socket }, waypoints.array_view());
	}
	return routes;
}

<* Constructors of `LayoutNode` (Rust: `impl LayoutNode`). *>
module egui_graph::layout_node;
import egui_graph, emath;

<* A node of the given size with no sockets (Rust: `LayoutNode::new`). *>
fn LayoutNode new(Vec2 size) => { .size = size };

<* Constructors and constants of `LayoutParams` (Rust: `impl LayoutParams`). *>
module egui_graph::layout_params;
import egui_graph, egui;

<* Default gap between adjacent layers along the flow direction (Rust: `LayoutParams::DEFAULT_LAYER_GAP`). *>
const float DEFAULT_LAYER_GAP = 50.0f;
<* Default gap between adjacent nodes within a layer (Rust: `LayoutParams::DEFAULT_NODE_GAP`). *>
const float DEFAULT_NODE_GAP = 25.0f;
<* Default gap between disconnected components of the graph (Rust: `LayoutParams::DEFAULT_COMPONENT_GAP`). *>
const float DEFAULT_COMPONENT_GAP = 50.0f;

<* Parameters for the given flow direction with default gaps (Rust: `LayoutParams::new`, also `From<egui::Direction>`). *>
fn LayoutParams new(egui::Direction flow)
{
	return {
		.flow = flow,
		.layer_gap_ = DEFAULT_LAYER_GAP,
		.node_gap_ = DEFAULT_NODE_GAP,
		.component_gap_ = DEFAULT_COMPONENT_GAP,
		.socket_aware_ = true,
		.straighten_edges_ = false,
	};
}
