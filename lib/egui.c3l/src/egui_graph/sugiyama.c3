<*
 The internals of the automatic layout (Rust: the private modules `egui_graph::layout::{acyclic, rank, order, place,
 route}` and the private helpers of `layout/mod.rs`).

 A dependency-free, port-aware layered ("Sugiyama") layout: nodes are assigned to layers along the flow direction,
 ordered within layers to minimise edge crossings, and positioned so that edges run as straight as possible - all
 computed per *socket* connection point rather than per node centre, following Schulze, Spönemann and von Hanxleden,
 "Drawing Layered Graphs with Port Constraints" (JVLC 2014).

 These items are crate-private in Rust. They are public here only so that the ported Rust unit tests can reach them;
 they are not part of the API. Scratch memory comes from `tmem`; results from the `allocator` argument (default
 `tmem`).
*>
module egui_graph::sugiyama;
import egui_graph, emath, egui, std::math @norecurse, std::collections::list, std::sort;

<* An edge between two vertex indices (Rust: `(usize, usize)`). *>
struct IxPair
{
	sz src;
	sz dst;
}

<* An edge between component-local node indices (Rust: `layout::CEdge`). *>
struct CEdge
{
	sz src;
	sz src_socket;
	sz dst;
	sz dst_socket;
}

<*
 A connected component of the graph, canonicalised into layout space: the main axis points from sources toward sinks
 and the cross axis spans each layer (Rust: `layout::CGraph`).
*>
struct CGraph
{
	<* Main-axis extent of each node. *>
	float[] size_main;
	<* Cross-axis extent of each node. *>
	float[] size_cross;
	<* Cross-axis offsets of each node's input sockets from its centre. *>
	float[][] in_anchors;
	<* Cross-axis offsets of each node's output sockets from its centre. *>
	float[][] out_anchors;
	CEdge[] edges;
}

<* The bounding box of a laid-out component in canonical space (Rust: `layout::Bounds`). *>
struct Bounds
{
	float min_main;
	float max_main;
	float min_cross;
	float max_cross;
}

fn float Bounds.main_extent(&self) => self.max_main - self.min_main;
fn float Bounds.cross_extent(&self) => self.max_cross - self.min_cross;

<* A `(main, cross)` point in canonical space (Rust: `(f32, f32)`). *>
alias MainCross = float[<2>];

<* A laid-out component, in canonical space (Rust: `layout::Placed`). *>
struct Placed
{
	<* Global node indices of the component's members. *>
	sz[] members;
	<* The shared flow direction of the component's members. *>
	egui::Direction flow;
	<* The `(main, cross)` centre of each member. *>
	MainCross[] centers;
	<* Corridor waypoints of each component edge. *>
	MainCross[][] routes;
	<* The global edge index of each component edge. *>
	sz[] edge_ixs;
	Bounds bounds;
}

// --- acyclic.rs -------------------------------------------------------------------------------------------------

<*
 For each edge, whether it must be traversed in reverse for the graph to be acyclic (Rust: `acyclic::break_cycles`).

 Implements the greedy heuristic of Eades, Lin and Smyth: repeatedly remove sinks (prepending to the right of a vertex
 sequence), then sources (appending to the left), then - if any vertices remain - the vertex maximising
 `outdeg - indeg`. Edges pointing right-to-left in the resulting sequence are reversed.

 Self-loops must be filtered out beforehand.
*>
fn bool[] break_cycles(sz num_nodes, IxPair[] edges, Allocator allocator = tmem)
{
	List{sz}[] out_adj = mem::temp_array(List{sz}, num_nodes);
	List{sz}[] in_adj = mem::temp_array(List{sz}, num_nodes);
	foreach (e : edges)
	{
		out_adj[e.src].push(e.dst);
		in_adj[e.dst].push(e.src);
	}
	sz[] outdeg = mem::temp_array(sz, num_nodes);
	sz[] indeg = mem::temp_array(sz, num_nodes);
	bool[] alive = mem::temp_array(bool, num_nodes);
	for (sz v = 0; v < num_nodes; v++)
	{
		outdeg[v] = out_adj[v].len();
		indeg[v] = in_adj[v].len();
		alive[v] = true;
	}
	sz remaining = num_nodes;
	List{sz} left;
	List{sz} right;
	left.init(tmem);
	right.init(tmem);
	while (remaining > 0)
	{
		while (true)
		{
			sz v = find_alive(alive, outdeg) ?? sz::max;
			if (v == sz::max) break;
			remove_vertex(v, alive, indeg, outdeg, out_adj, in_adj);
			remaining--;
			right.push(v);
		}
		while (true)
		{
			sz v = find_alive(alive, indeg) ?? sz::max;
			if (v == sz::max) break;
			remove_vertex(v, alive, indeg, outdeg, out_adj, in_adj);
			remaining--;
			left.push(v);
		}
		// `max_by_key(|v| (outdeg - indeg, Reverse(v)))`: the largest delta, the smallest index among equals.
		bool found = false;
		sz best = 0;
		sz best_delta = 0;
		for (sz v = 0; v < num_nodes; v++)
		{
			if (!alive[v]) continue;
			sz delta = (sz)outdeg[v] - (sz)indeg[v];
			if (!found || delta > best_delta)
			{
				found = true;
				best = v;
				best_delta = delta;
			}
		}
		if (found)
		{
			remove_vertex(best, alive, indeg, outdeg, out_adj, in_adj);
			remaining--;
			left.push(best);
		}
	}
	sz[] order = mem::temp_array(sz, num_nodes);
	sz i = 0;
	foreach (v : left) order[v] = i++;
	for (sz j = right.len(); j > 0; j--) order[right[j - 1]] = i++;
	bool[] reversed = alloc::new_array(allocator, bool, edges.len);
	foreach (k, e : edges) reversed[k] = order[e.src] > order[e.dst];
	return reversed;
}

<* The first alive vertex whose `deg` is zero. *>
fn sz? find_alive(bool[] alive, sz[] deg) @private
{
	foreach (v, a : alive)
	{
		if (a && deg[v] == 0) return v;
	}
	return NOT_FOUND~;
}

fn void remove_vertex(sz v, bool[] alive, sz[] indeg, sz[] outdeg, List{sz}[] out_adj, List{sz}[] in_adj) @private
{
	alive[v] = false;
	foreach (w : out_adj[v])
	{
		if (alive[w]) indeg[w]--;
	}
	foreach (w : in_adj[v])
	{
		if (alive[w]) outdeg[w]--;
	}
}

// --- rank.rs ----------------------------------------------------------------------------------------------------

<*
 Assign every vertex to a layer such that `layer[src] < layer[dst]` holds for every edge (Rust: `rank::assign_layers`).

 Longest-path layering via a topological pass, followed by a pass pulling every source down to just above its
 shallowest successor (avoiding the long edges that longest-path otherwise produces from sources). The input must be
 acyclic.
*>
fn sz[] assign_layers(sz num_nodes, IxPair[] edges, Allocator allocator = tmem)
{
	List{sz}[] out_adj = mem::temp_array(List{sz}, num_nodes);
	sz[] indeg = mem::temp_array(sz, num_nodes);
	foreach (e : edges)
	{
		out_adj[e.src].push(e.dst);
		indeg[e.dst]++;
	}
	sz[] layer = alloc::new_array(allocator, sz, num_nodes);
	sz[] pending = mem::temp_array(sz, num_nodes);
	pending[..] = indeg[..];
	List{sz} stack;
	stack.init(tmem);
	for (sz v = 0; v < num_nodes; v++)
	{
		if (indeg[v] == 0) stack.push(v);
	}
	while (try v = stack.pop())
	{
		foreach (w : out_adj[v])
		{
			layer[w] = math::max(layer[w], layer[v] + 1);
			pending[w]--;
			if (pending[w] == 0) stack.push(w);
		}
	}
	// Pull each source down to just above its shallowest successor.
	for (sz v = 0; v < num_nodes; v++)
	{
		if (indeg[v] != 0 || out_adj[v].is_empty()) continue;
		sz min_succ = sz::max;
		foreach (w : out_adj[v]) min_succ = math::min(min_succ, layer[w]);
		layer[v] = min_succ - 1;
	}
	return layer;
}

// --- order.rs ---------------------------------------------------------------------------------------------------

<*
 A proper layered graph: every segment spans exactly one layer gap (Rust: `order::ProperGraph`).

 Vertices `0..num_real` are the component's nodes; the rest are dummy vertices introduced to split edges spanning
 multiple layers.
*>
struct ProperGraph
{
	<* The number of real vertices. *>
	sz num_real;
	<* The vertex order within each layer. *>
	sz[][] layers;
	<* The in-layer position of every vertex (inverse of `layers`). *>
	sz[] pos;
	<* All edge segments. *>
	Segment[] segments;
	<* Per-vertex segments connecting to the previous layer. *>
	sz[][] back;
	<* Per-vertex segments connecting to the next layer. *>
	sz[][] fwd;
	<* Per input edge, the chain of dummy vertices created for it, ordered from the earlier to the later layer. *>
	sz[][] edge_dummies;
}

<* A port's position among the distinct connection points on one side of a vertex, ordered along the cross axis (Rust: `order::PortRank`). *>
struct PortRank
{
	sz index;
	sz count;
}

<* Fractional in-`(0, 1)` cross-order offset used in barycenters. *>
fn float PortRank.frac(self) => (float)(self.index + 1) / (float)(self.count + 1);

<* A piece of an edge spanning one layer gap, from `src` to `dst` in the following layer (Rust: `order::Segment`). *>
struct Segment
{
	sz src;
	sz dst;
	<* Cross-axis offset of the connection point from `src`'s centre. *>
	float src_anchor;
	<* Cross-axis offset of the connection point from `dst`'s centre. *>
	float dst_anchor;
	<* The rank of the connection point among `src`'s forward ports. *>
	PortRank src_port;
	<* The rank of the connection point among `dst`'s backward ports. *>
	PortRank dst_port;
	<* The number of segments in the edge that this segment is a piece of. *>
	sz chain;
}

<*
 Identifies a distinct connection point on a real vertex.

 Multi-edges sharing a socket share a port; an input and an output socket are distinct ports even when their offsets
 coincide.
*>
struct PortKey @private
{
	float anchor;
	bool output;
	sz socket;
}

<* `PortKey`, or none for a dummy endpoint (Rust: `Option<PortKey>`). *>
struct MaybeKey @private
{
	bool has;
	PortKey key;
}

<* Order port keys along the cross axis. *>
fn int key_cmp(PortKey a, PortKey b) @private
{
	int c = egui_graph::total_cmp(a.anchor, b.anchor);
	if (c != 0) return c;
	if (a.output != b.output) return a.output ? 1 : -1;
	return a.socket < b.socket ? -1 : (a.socket > b.socket ? 1 : 0);
}

<* The anchor offset of `socket` within `anchors`, falling back to the cross-axis centre for sockets without a known offset (Rust: `layout::anchor`). *>
fn float anchor(float[] anchors, sz socket) => socket < anchors.len ? anchors[socket] : 0.0f;

<*
 Build the proper layered graph for a component, splitting edges that span multiple layers with dummy vertices and
 resolving the port rank of every segment endpoint (Rust: `order::build_proper`).

 The initial vertex ordering is a DFS from the sources in index order. Everything is allocated with `allocator`.
*>
fn ProperGraph build_proper(CGraph* cg, bool[] reversed, sz[] layer, Allocator allocator = tmem)
{
	sz num_real = cg.size_main.len;
	sz num_layers = 0;
	foreach (l : layer) num_layers = math::max(num_layers, l + 1);
	List{sz} layer_of;
	layer_of.init(tmem);
	foreach (l : layer) layer_of.push(l);
	List{Segment} segments;
	segments.init(tmem);
	sz[][] edge_dummies = alloc::new_array(allocator, sz[], cg.edges.len);
	// The socket-derived key of each segment endpoint, for resolving port ranks once all segments exist.
	List{MaybeKey[2]} endpoint_keys;
	endpoint_keys.init(tmem);

	foreach (e, edge : cg.edges)
	{
		PortKey out_key = { anchor(cg.out_anchors[edge.src], edge.src_socket), true, edge.src_socket };
		PortKey in_key = { anchor(cg.in_anchors[edge.dst], edge.dst_socket), false, edge.dst_socket };
		// Orient the segment chain from the earlier to the later layer; reversed edges keep their true socket anchors.
		sz a = edge.src;
		sz b = edge.dst;
		PortKey a_key = out_key;
		PortKey b_key = in_key;
		if (reversed[e])
		{
			a = edge.dst;
			b = edge.src;
			a_key = in_key;
			b_key = out_key;
		}
		sz la = layer_of[a];
		sz lb = layer_of[b];
		sz chain = lb - la;
		List{sz} dummies;
		dummies.init(tmem);
		sz prev = a;
		MaybeKey prev_key = { true, a_key };
		for (sz l = la + 1; l < lb; l++)
		{
			sz dummy = layer_of.len();
			layer_of.push(l);
			dummies.push(dummy);
			push_segment(&segments, &endpoint_keys, chain, prev, prev_key, dummy, {});
			prev = dummy;
			prev_key = {};
		}
		push_segment(&segments, &endpoint_keys, chain, prev, prev_key, b, { true, b_key });
		edge_dummies[e] = alloc::new_array(allocator, sz, dummies.len());
		foreach (i, d : dummies) edge_dummies[e][i] = d;
	}

	// Resolve port ranks from the distinct keys per vertex and direction.
	List{PortKey}[] fwd_keys = mem::temp_array(List{PortKey}, num_real);
	List{PortKey}[] back_keys = mem::temp_array(List{PortKey}, num_real);
	foreach (s, &seg : segments)
	{
		MaybeKey[2] k = endpoint_keys[s];
		if (k[0].has) fwd_keys[seg.src].push(k[0].key);
		if (k[1].has) back_keys[seg.dst].push(k[1].key);
	}
	PortKey[][] fwd_sorted = mem::temp_array(PortKey[], num_real);
	PortKey[][] back_sorted = mem::temp_array(PortKey[], num_real);
	for (sz v = 0; v < num_real; v++)
	{
		fwd_sorted[v] = sorted_dedup(fwd_keys[v].array_view());
		back_sorted[v] = sorted_dedup(back_keys[v].array_view());
	}
	Segment[] segs = alloc::new_array(allocator, Segment, segments.len());
	foreach (s, seg : segments)
	{
		segs[s] = seg;
		MaybeKey[2] k = endpoint_keys[s];
		if (k[0].has) segs[s].src_port = port_rank(fwd_sorted[seg.src], k[0].key);
		if (k[1].has) segs[s].dst_port = port_rank(back_sorted[seg.dst], k[1].key);
	}

	sz num_v = layer_of.len();
	List{sz}[] fwd_l = mem::temp_array(List{sz}, num_v);
	List{sz}[] back_l = mem::temp_array(List{sz}, num_v);
	foreach (s, &seg : segs)
	{
		fwd_l[seg.src].push(s);
		back_l[seg.dst].push(s);
	}
	sz[][] fwd = to_slices(fwd_l, allocator);
	sz[][] back = to_slices(back_l, allocator);

	// Initial ordering: DFS from the sources in index order, appending each vertex to its layer on first visit.
	List{sz}[] layers_l = mem::temp_array(List{sz}, num_layers);
	bool[] visited = mem::temp_array(bool, num_v);
	List{sz} stack;
	stack.init(tmem);
	for (sz v = num_v; v > 0; v--)
	{
		if (back[v - 1].len == 0) stack.push(v - 1);
	}
	while (try v = stack.pop())
	{
		if (visited[v]) continue;
		visited[v] = true;
		layers_l[layer_of[v]].push(v);
		for (sz i = fwd[v].len; i > 0; i--) stack.push(segs[fwd[v][i - 1]].dst);
	}
	// Every vertex of a weakly-connected DAG is reachable from its sources, but stay total in case of an unexpected
	// input.
	for (sz v = 0; v < num_v; v++)
	{
		if (!visited[v]) layers_l[layer_of[v]].push(v);
	}
	sz[][] layers = to_slices(layers_l, allocator);
	sz[] pos = alloc::new_array(allocator, sz, num_v);
	foreach (l : layers)
	{
		foreach (i, v : l) pos[v] = i;
	}
	return { num_real, layers, pos, segs, back, fwd, edge_dummies };
}

fn sz[][] to_slices(List{sz}[] lists, Allocator allocator) @private
{
	sz[][] out = alloc::new_array(allocator, sz[], lists.len);
	foreach (i, &l : lists)
	{
		out[i] = alloc::new_array(allocator, sz, l.len());
		foreach (j, v : *l) out[i][j] = v;
	}
	return out;
}

fn PortKey[] sorted_dedup(PortKey[] keys) @private
{
	PortKey[] k = mem::temp_array(PortKey, keys.len);
	k[..] = keys[..];
	mergesort(k, &key_cmp);
	sz n = 0;
	foreach (key : k)
	{
		if (n > 0 && key_cmp(k[n - 1], key) == 0) continue;
		k[n++] = key;
	}
	return k[:n];
}

fn void push_segment(List{Segment}* segments, List{MaybeKey[2]}* endpoint_keys, sz chain, sz src, MaybeKey src_key,
	sz dst, MaybeKey dst_key) @private
{
	segments.push({
		.src = src,
		.dst = dst,
		.src_anchor = src_key.has ? src_key.key.anchor : 0.0f,
		.dst_anchor = dst_key.has ? dst_key.key.anchor : 0.0f,
		.src_port = { 0, 1 },
		.dst_port = { 0, 1 },
		.chain = chain,
	});
	endpoint_keys.push({ src_key, dst_key });
}

<* The rank of `key` within a vertex side's sorted, deduplicated port list. *>
fn PortRank port_rank(PortKey[] keys, PortKey key) @private
{
	sz index = 0;
	foreach (i, k : keys)
	{
		if (key_cmp(k, key) == 0)
		{
			index = i;
			break;
		}
	}
	return { index, keys.len };
}

<*
 Reorder vertices within their layers to reduce segment crossings via alternating port-rank barycenter sweeps, keeping
 the best ordering encountered (Rust: `order::minimize_crossings`).
*>
fn void minimize_crossings(ProperGraph* g)
{
	// Sweep pairs rarely improve the ordering beyond this bound.
	const sz MAX_SWEEP_PAIRS = 4;
	sz[][] best = clone_layers(g.layers);
	sz best_crossings = count_crossings(g);
	for (sz s = 0; s < MAX_SWEEP_PAIRS; s++)
	{
		if (best_crossings == 0) break;
		for (sz l = 1; l < g.layers.len; l++) reorder_layer(g, l, true);
		for (sz l = g.layers.len > 0 ? g.layers.len - 1 : 0; l > 0; l--) reorder_layer(g, l - 1, false);
		sz crossings = count_crossings(g);
		if (crossings < best_crossings)
		{
			best_crossings = crossings;
			best = clone_layers(g.layers);
		}
		else
		{
			break;
		}
	}
	foreach (l, layer : best)
	{
		g.layers[l][..] = layer[..];
		foreach (i, v : layer) g.pos[v] = i;
	}
}

fn sz[][] clone_layers(sz[][] layers) @private
{
	sz[][] out = mem::temp_array(sz[], layers.len);
	foreach (i, l : layers)
	{
		out[i] = mem::temp_array(sz, l.len);
		out[i][..] = l[..];
	}
	return out;
}

struct Keyed @private
{
	float key;
	sz v;
}

<*
 Stable-sort the vertices of layer `l` by the mean port rank of their neighbours on the fixed side; vertices without
 neighbours on that side keep their position.
*>
fn void reorder_layer(ProperGraph* g, sz l, bool toward_back) @private
{
	sz[] layer = g.layers[l];
	Keyed[] keyed = mem::temp_array(Keyed, layer.len);
	foreach (i, v : layer)
	{
		sz[] segs = toward_back ? g.back[v] : g.fwd[v];
		float key;
		if (segs.len == 0)
		{
			key = (float)g.pos[v];
		}
		else
		{
			float sum = 0.0f;
			foreach (s : segs)
			{
				Segment* seg = &g.segments[s];
				sum += toward_back ? (float)g.pos[seg.src] + seg.src_port.frac() : (float)g.pos[seg.dst] + seg.dst_port.frac();
			}
			key = sum / (float)segs.len;
		}
		keyed[i] = { key, v };
	}
	mergesort(keyed, fn int(Keyed a, Keyed b) => egui_graph::total_cmp(a.key, b.key));
	foreach (i, k : keyed)
	{
		g.pos[k.v] = i;
		layer[i] = k.v;
	}
}

<* The number of segment crossings over all layer gaps (Rust: `order::count_crossings`). *>
fn sz count_crossings(ProperGraph* g)
{
	sz total = 0;
	for (sz l = 0; l + 1 < g.layers.len; l++) total += count_crossings_bilayer(g, l);
	return total;
}

struct SegKey @private
{
	sz src_pos;
	sz src_port;
	sz dst_pos;
	sz dst_port;
}

macro bool @tuple_lt(sz a0, sz a1, sz b0, sz b1) @private => a0 < b0 || (a0 == b0 && a1 < b1);

<*
 Count crossings between the segments spanning the gap after layer `l`.

 Counted at port level: segments are keyed by `(vertex position, port index)` at both ends, and a pair crosses iff its
 keys are strictly oppositely ordered. Segments sharing a port never cross each other.
*>
fn sz count_crossings_bilayer(ProperGraph* g, sz l) @private
{
	List{SegKey} keys;
	keys.init(tmem);
	foreach (v : g.layers[l])
	{
		foreach (s : g.fwd[v])
		{
			Segment* seg = &g.segments[s];
			keys.push({ g.pos[seg.src], seg.src_port.index, g.pos[seg.dst], seg.dst_port.index });
		}
	}
	sz crossings = 0;
	for (sz i = 0; i < keys.len(); i++)
	{
		SegKey a = keys[i];
		for (sz j = i + 1; j < keys.len(); j++)
		{
			SegKey b = keys[j];
			bool src_lt = @tuple_lt(a.src_pos, a.src_port, b.src_pos, b.src_port);
			bool src_gt = @tuple_lt(b.src_pos, b.src_port, a.src_pos, a.src_port);
			bool dst_lt = @tuple_lt(a.dst_pos, a.dst_port, b.dst_pos, b.dst_port);
			bool dst_gt = @tuple_lt(b.dst_pos, b.dst_port, a.dst_pos, a.dst_port);
			if ((src_lt && dst_gt) || (src_gt && dst_lt)) crossings++;
		}
	}
	return crossings;
}

// --- place.rs ---------------------------------------------------------------------------------------------------

<*
 Cross-axis centre coordinates for every vertex via the priority method, aligning socket anchor points rather than node
 centres (Rust: `place::assign_cross`).

 Layers start packed at minimum separation, then alternating sweeps move each vertex toward the median of its
 fixed-side anchor targets, pushing strictly lower-priority vertices along and never violating separation. With
 `straighten_edges`, a last pass then moves vertices to where more segments run straight. See `straighten`.
*>
fn float[] assign_cross(ProperGraph* g, float[] size_cross, float node_gap, bool straighten_edges, Allocator allocator = tmem)
{
	// Placement settles quickly; further sweeps barely move vertices.
	const sz HALF_SWEEPS = 4;
	float[] x = alloc::new_array(allocator, float, size_cross.len);
	foreach (layer : g.layers)
	{
		float cursor = 0.0f;
		foreach (i, v : layer)
		{
			if (i > 0) cursor += separation(g.num_real, size_cross, node_gap, layer[i - 1], v);
			x[v] = cursor;
		}
	}
	for (sz sweep = 0; sweep < HALF_SWEEPS; sweep++)
	{
		if (sweep % 2 == 0)
		{
			for (sz l = 1; l < g.layers.len; l++) place_layer(g, x, size_cross, node_gap, l, true, straighten_edges);
		}
		else
		{
			for (sz l = g.layers.len > 0 ? g.layers.len - 1 : 0; l > 0; l--)
			{
				place_layer(g, x, size_cross, node_gap, l - 1, false, straighten_edges);
			}
		}
	}
	if (straighten_edges) straighten(g, x, size_cross, node_gap);
	return x;
}

<*
 Main-axis centre coordinates: each layer occupies a band sized to its largest vertex, with `layer_gap` between bands
 (Rust: `place::assign_main`).
*>
fn float[] assign_main(ProperGraph* g, float[] size_main, float layer_gap, Allocator allocator = tmem)
{
	float[] main = alloc::new_array(allocator, float, size_main.len);
	float cursor = 0.0f;
	foreach (layer : g.layers)
	{
		float band = 0.0f;
		foreach (v : layer) band = math::max(band, size_main[v]);
		foreach (v : layer) main[v] = cursor + band * 0.5f;
		cursor += band + layer_gap;
	}
	return main;
}

<*
 The minimum distance between the centres of cross-axis neighbours (Rust: `place::separation`).

 Dummy vertices (edge channels) pack at half the node gap.
*>
fn float separation(sz num_real, float[] size_cross, float node_gap, sz a, sz b)
{
	float gap = a >= num_real || b >= num_real ? node_gap * 0.5f : node_gap;
	return size_cross[a] * 0.5f + gap + size_cross[b] * 0.5f;
}

struct PrioIx @private
{
	sz prio;
	sz i;
}

<* One placement pass over layer `l`, deriving desired positions from the previous (`toward_back`) or next layer. *>
fn void place_layer(ProperGraph* g, float[] x, float[] size_cross, float node_gap, sz l, bool toward_back,
	bool straighten_edges) @private
{
	sz[] layer = g.layers[l];
	// Dummies have the highest priority (straightening long edges), then vertices by fixed-side degree.
	sz[] prio = mem::temp_array(sz, layer.len);
	PrioIx[] order = mem::temp_array(PrioIx, layer.len);
	foreach (i, v : layer)
	{
		if (v >= g.num_real)
		{
			prio[i] = sz::max;
		}
		else
		{
			prio[i] = toward_back ? g.back[v].len : g.fwd[v].len;
		}
		order[i] = { prio[i], i };
	}
	mergesort(order, fn int(PrioIx a, PrioIx b) => a.prio > b.prio ? -1 : (a.prio < b.prio ? 1 : 0));
	foreach (o : order)
	{
		sz i = o.i;
		sz v = layer[i];
		sz[] segs = toward_back ? g.back[v] : g.fwd[v];
		if (segs.len == 0) continue;
		// Desired position: the median anchor-to-anchor alignment target. Between two middle targets, straightening
		// takes the nearer one, so that one edge runs straight rather than neither.
		float[] targets = mem::temp_array(float, segs.len);
		foreach (k, s : segs)
		{
			Segment* seg = &g.segments[s];
			targets[k] = toward_back ? x[seg.src] + seg.src_anchor - seg.dst_anchor : x[seg.dst] + seg.dst_anchor - seg.src_anchor;
		}
		mergesort(targets, &egui_graph::total_cmp);
		sz mid = targets.len / 2;
		float desired;
		if (targets.len % 2 == 1)
		{
			desired = targets[mid];
		}
		else if (!straighten_edges)
		{
			desired = (targets[mid - 1] + targets[mid]) * 0.5f;
		}
		else if (math::abs(targets[mid - 1] - x[v]) <= math::abs(targets[mid] - x[v]))
		{
			desired = targets[mid - 1];
		}
		else
		{
			desired = targets[mid];
		}
		nudge(x, size_cross, node_gap, g.num_real, layer, prio, i, desired);
	}
}

<* A vertex move: `(vertex, new position)`. *>
struct Move @private
{
	sz v;
	float at;
}

<* A target position with its weight (Rust: `(f32, f32)` of `place::targets`). *>
struct Target @private
{
	float t;
	float w;
}

<*
 Move vertices to positions where more segments run straight.

 A move may push the vertices beside it along the layer, as `nudge` does, so the layer order and the minimum
 separation hold. A move is taken only when it straightens more of the layer's edges, as `targets` weighs them, so
 the passes settle.
*>
fn void straighten(ProperGraph* g, float[] x, float[] size_cross, float node_gap) @private
{
	const sz PASSES = 8;
	// Gains below this are float noise, not a straighter edge.
	const float MIN_GAIN = 1e-3f;
	for (sz pass = 0; pass < PASSES; pass++)
	{
		bool moved = false;
		foreach (layer : g.layers)
		{
			for (sz i = 0; i < layer.len; i++)
			{
				sz v = layer[i];
				bool found = false;
				float best_gain;
				float best_travel;
				Move[] best_moves;
				foreach (target : targets(g, x, v))
				{
					float t = target.t;
					if (t == x[v]) continue;
					Move[] moves = pushed(g.num_real, size_cross, node_gap, layer, x, i, t);
					float gain = 0.0f;
					float travel = 0.0f;
					foreach (m : moves)
					{
						gain += straightness(g, x, m.v, m.at) - straightness(g, x, m.v, x[m.v]);
						travel += math::abs(m.at - x[m.v]);
					}
					if (!(gain > MIN_GAIN)) continue;
					// `max_by(gain, then less travel)`, keeping the last of equal elements as Rust's `max_by` does.
					int c = found ? egui_graph::total_cmp(gain, best_gain) : 1;
					if (c == 0) c = egui_graph::total_cmp(best_travel, travel);
					if (!found || c >= 0)
					{
						found = true;
						best_gain = gain;
						best_travel = travel;
						best_moves = moves;
					}
				}
				if (found)
				{
					foreach (m : best_moves) x[m.v] = m.at;
					moved = true;
				}
			}
		}
		if (!moved) break;
	}
}

<*
 The new positions of the vertices that move when `layer[i]` moves to `to`, with the vertices beyond it pushed along
 to keep their separation.
*>
fn Move[] pushed(sz num_real, float[] size_cross, float node_gap, sz[] layer, float[] x, sz i, float to) @private
{
	List{Move} moves;
	moves.init(tmem);
	moves.push({ layer[i], to });
	float last = to;
	if (to > x[layer[i]])
	{
		for (sz j = i; j + 1 < layer.len; j++)
		{
			float min = last + separation(num_real, size_cross, node_gap, layer[j], layer[j + 1]);
			if (x[layer[j + 1]] >= min) break;
			moves.push({ layer[j + 1], min });
			last = min;
		}
	}
	else
	{
		for (sz j = i; j > 0; j--)
		{
			float max = last - separation(num_real, size_cross, node_gap, layer[j - 1], layer[j]);
			if (x[layer[j - 1]] <= max) break;
			moves.push({ layer[j - 1], max });
			last = max;
		}
	}
	return moves.array_view();
}

<*
 The positions of `v` at which one of its segments runs straight, each with the weight of that segment. A segment of
 an edge in `n` segments weighs `1 / n`, so a long edge counts once, and only when all its segments run straight.
*>
fn Target[] targets(ProperGraph* g, float[] x, sz v) @private
{
	Target[] out = mem::temp_array(Target, g.back[v].len + g.fwd[v].len);
	sz n = 0;
	foreach (s : g.back[v])
	{
		Segment* seg = &g.segments[s];
		out[n++] = { x[seg.src] + seg.src_anchor - seg.dst_anchor, 1.0f / (float)seg.chain };
	}
	foreach (s : g.fwd[v])
	{
		Segment* seg = &g.segments[s];
		out[n++] = { x[seg.dst] + seg.dst_anchor - seg.src_anchor, 1.0f / (float)seg.chain };
	}
	return out;
}

<* The weight of the segments of `v` that run straight with `v` at `at`. See `targets`. *>
fn float straightness(ProperGraph* g, float[] x, sz v, float at) @private
{
	// Offsets this small draw as a straight line.
	const float EPSILON = 0.01f;
	float sum = 0.0f;
	foreach (t : targets(g, x, v))
	{
		if (math::abs(t.t - at) < EPSILON) sum += t.w;
	}
	return sum;
}

<*
 Move `layer[i]` as close to `desired` as allowed, pushing strictly lower-priority vertices along while maintaining
 minimum separation, and never moving equal-or-higher-priority vertices.
*>
fn void nudge(float[] x, float[] size_cross, float node_gap, sz num_real, sz[] layer, sz[] prio, sz i, float desired) @private
{
	sz v = layer[i];
	if (desired > x[v])
	{
		float limit = float::inf;
		float sum_sep = 0.0f;
		for (sz j = i + 1; j < layer.len; j++)
		{
			sum_sep += separation(num_real, size_cross, node_gap, layer[j - 1], layer[j]);
			if (prio[j] >= prio[i])
			{
				limit = x[layer[j]] - sum_sep;
				break;
			}
		}
		x[v] = egui_graph::f32_max(egui_graph::f32_min(desired, limit), x[v]);
		for (sz j = i + 1; j < layer.len; j++)
		{
			float min_x = x[layer[j - 1]] + separation(num_real, size_cross, node_gap, layer[j - 1], layer[j]);
			if (x[layer[j]] >= min_x) break;
			x[layer[j]] = min_x;
		}
	}
	else if (desired < x[v])
	{
		float limit = -float::inf;
		float sum_sep = 0.0f;
		for (sz j = i; j > 0; j--)
		{
			sum_sep += separation(num_real, size_cross, node_gap, layer[j - 1], layer[j]);
			if (prio[j - 1] >= prio[i])
			{
				limit = x[layer[j - 1]] + sum_sep;
				break;
			}
		}
		x[v] = egui_graph::f32_min(egui_graph::f32_max(desired, limit), x[v]);
		for (sz j = i; j > 0; j--)
		{
			float max_x = x[layer[j]] - separation(num_real, size_cross, node_gap, layer[j - 1], layer[j]);
			if (x[layer[j - 1]] <= max_x) break;
			x[layer[j - 1]] = max_x;
		}
	}
}

// --- route.rs ---------------------------------------------------------------------------------------------------

<*
 Recursively detour the segment `p -> q` around the nearest node it crosses, appending the detour waypoints in path
 order (Rust: `route::dodge`).

 Each detour rounds the nearer cross-axis side of the blocking node at the node's main-axis centre, mirroring the
 corridor waypoints the layered layout produces. Nodes containing either endpoint cannot be dodged and are skipped.
*>
fn void dodge(Rect[] rects, sz skip_a, sz skip_b, bool horizontal, float clearance, Pos2 p, Pos2 q, sz depth,
	List{Pos2}* out)
{
	if (depth == 0) return;
	// The nearest node crossed by the segment, with clearance.
	bool hit = false;
	float hit_t;
	Rect hit_rect;
	foreach (n, r : rects)
	{
		if (n == skip_a || n == skip_b) continue;
		Rect rect = r.expand(clearance);
		if (rect.contains(p) || rect.contains(q)) continue;
		if (try t = segment_rect_entry(p, q, rect))
		{
			// `min_by` keeps the first of equal elements.
			if (!hit || egui_graph::total_cmp(t, hit_t) < 0)
			{
				hit = true;
				hit_t = t;
				hit_rect = rect;
			}
		}
	}
	if (!hit) return;
	Pos2 wp;
	if (horizontal)
	{
		float y = (p.y + q.y) * 0.5f < hit_rect.center().y ? hit_rect.min.y : hit_rect.max.y;
		wp = { hit_rect.center().x, y };
	}
	else
	{
		float x = (p.x + q.x) * 0.5f < hit_rect.center().x ? hit_rect.min.x : hit_rect.max.x;
		wp = { x, hit_rect.center().y };
	}
	dodge(rects, skip_a, skip_b, horizontal, clearance, p, wp, depth - 1, out);
	out.push(wp);
	dodge(rects, skip_a, skip_b, horizontal, clearance, wp, q, depth - 1, out);
}

<* The parameter at which the segment `p + t * (q - p)` first enters `rect`, if it does so for `t` within `0..=1`. *>
fn float? segment_rect_entry(Pos2 p, Pos2 q, Rect rect)
{
	Vec2 d = q - p;
	float t_min = 0.0f;
	float t_max = 1.0f;
	for (int axis = 0; axis < 2; axis++)
	{
		float p0 = p[axis];
		float d0 = d[axis];
		float min = rect.min[axis];
		float max = rect.max[axis];
		if (math::abs(d0) < (float)math::FLOAT_EPSILON)
		{
			if (p0 < min || p0 > max) return NOT_FOUND~;
		}
		else
		{
			float t0 = (min - p0) / d0;
			float t1 = (max - p0) / d0;
			float lo = egui_graph::f32_min(t0, t1);
			float hi = egui_graph::f32_max(t0, t1);
			t_min = egui_graph::f32_max(t_min, lo);
			t_max = egui_graph::f32_min(t_max, hi);
			if (t_min > t_max) return NOT_FOUND~;
		}
	}
	return t_min;
}
