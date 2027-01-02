<*
 Bezier curves for presenting edges between nodes (Rust: `egui_graph::bezier`, src/bezier.rs).

 `Cubic` is a single cubic curve; `Path` is a piecewise-cubic path, curved or stepped, from an edge's output socket
 to its input socket, optionally through a sequence of waypoints. Constructors are in `egui_graph::cubic` and
 `egui_graph::path`.
*>
module egui_graph;
import emath, std::math @norecurse;

<* A very basic cubic bezier type for presenting edges between nodes (Rust: `egui_graph::bezier::Cubic`). *>
struct Cubic
{
	Pos2 from;
	Pos2 ctrl1;
	Pos2 ctrl2;
	Pos2 to;
}

<*
 A piecewise-cubic path, curved or stepped, from an edge's output socket to its input socket, optionally through a
 sequence of waypoints (Rust: `egui_graph::bezier::Path`).

 Waypoints route edges through the corridors reserved by the automatic layout. A curved path without waypoints is a
 single `Cubic`.

 The segments are owned by the path (allocated with the allocator it was made with); `free` releases them. A path made
 with `tmem` (the default) needs no `free`.
*>
struct Path
{
	Cubic[] segments_;
	Allocator allocator;
}

<* The least distance a stepped path runs along the flow from a stop before it turns to go around. See `path::step_via`. *>
const float STEP_STUB = 12.0f;

<* The handle length, as a share of the radius, of a cubic that draws a quarter circle. *>
const float QUARTER_CIRCLE = 0.5522848f;

<* `f32::EPSILON`. *>
const float F32_EPSILON = (float)math::FLOAT_EPSILON;

<* A total order on floats, as Rust's `f32::total_cmp` (`-NaN < -inf < ... < -0 < +0 < ... < inf < NaN`). *>
fn int total_cmp(float a, float b)
{
	int left = bitcast(a, int);
	int right = bitcast(b, int);
	left ^= (int)(((uint)(left >> 31)) >> 1);
	right ^= (int)(((uint)(right >> 31)) >> 1);
	return left < right ? -1 : (left > right ? 1 : 0);
}

<*
 The number of samples `Cubic.flatten` takes for a path of length `distance` (Rust:
 `((distance / distance_per_point).round() as usize).max(1)`, with the saturating float-to-int cast).
*>
fn sz flatten_samples(float distance, float distance_per_point) @private
{
	float s = math::round(distance / distance_per_point);
	if (!(s >= 1.0f)) return 1;
	if (s > 1e7f) return 10_000_000;
	return (sz)s;
}

<* Sample the curve at `t`, where `t` is in the range 0..=1 (Rust: `Cubic::sample`). *>
fn Pos2 Cubic.sample(&self, float t)
{
	float t2 = t * t;
	float t3 = t2 * t;
	float one_t = 1.0f - t;
	float one_t2 = one_t * one_t;
	float one_t3 = one_t2 * one_t;
	return self.from * one_t3 + self.ctrl1 * 3.0f * one_t2 * t + self.ctrl2 * 3.0f * one_t * t2 + self.to * t3;
}

<* The number of segments `flatten` divides the curve into (it yields one more point than this). *>
fn sz Cubic.flatten_segments(&self, float distance_per_point)
{
	float distance = self.from.distance(self.ctrl1) + self.ctrl1.distance(self.ctrl2) + self.ctrl2.distance(self.to);
	return flatten_samples(distance, distance_per_point);
}

<*
 Flatten the curve into a list of points, ready to draw a polyline (Rust: `Cubic::flatten`, which returns an iterator;
 here the points are allocated with `allocator`).

 Determines the number of points by first calculating the total distance of the path *from -> ctrl1 -> ctrl2 -> to*
 and then dividing that distance by the given distance per point.

 **NOTE**: This should probably use a `tolerance`, however this involves calculating derivatives and is significantly
 more complicated than just estimating a number of points based on the distance between each of the points in the
 curve. This is imperfect, but hopefully does the job for drawing edges.
*>
fn Pos2[] Cubic.flatten(&self, float distance_per_point, Allocator allocator = tmem)
{
	sz samples = self.flatten_segments(distance_per_point);
	Pos2[] pts = alloc::new_array(allocator, Pos2, samples + 1);
	for (sz ix = 0; ix <= samples; ix++) pts[ix] = self.sample((float)ix / (float)samples);
	return pts;
}

<*
 Find the approximate closest point on the curve to the given point `target` (Rust: `Cubic::closest_point`).

 **NOTE**: Currently, this does a brute-force search along a `flatten`ned curve. Eventually we should implement a more
 efficient approach, however this should be plenty efficient for simple edge selection (the main use-case for this
 method).
*>
fn Pos2 Cubic.closest_point(&self, float distance_per_point, Pos2 target)
{
	Pos2 closest = self.from;
	float closest_sq = float::max;
	sz samples = self.flatten_segments(distance_per_point);
	for (sz ix = 0; ix <= samples; ix++)
	{
		Pos2 p = self.sample((float)ix / (float)samples);
		float dist_sq = p.distance_sq(target);
		if (dist_sq < closest_sq)
		{
			closest = p;
			closest_sq = dist_sq;
		}
	}
	return closest;
}

<* Short-hand for producing the maximum possible bounds for the curve without performing any interpolation. *>
fn Rect Cubic.max_bounds(&self)
{
	Rect r = rect::from_min_max(self.from, self.to);
	r.extend_with(self.ctrl1);
	r.extend_with(self.ctrl2);
	return r;
}

<*
 Whether or not the curve intersects the given line from `line_a` to `line_b` (Rust: `Cubic::intersects_line`, which
 takes the line as a tuple).

 **NOTE**: Currently, this does a brute-force search along a `flatten`ned curve. Eventually we should implement a more
 efficient approach, however this should be plenty efficient for simple edge selection (the main use-case for this
 method).
*>
fn bool Cubic.intersects_line(&self, float distance_per_point, Pos2 line_a, Pos2 line_b)
{
	if (!rect_intersects_line(self.max_bounds(), line_a, line_b)) return false;
	sz samples = self.flatten_segments(distance_per_point);
	Pos2 b1 = self.sample(0.0f);
	for (sz ix = 1; ix <= samples; ix++)
	{
		Pos2 b2 = self.sample((float)ix / (float)samples);
		if (lines_intersect(line_a, line_b, b1, b2)) return true;
		b1 = b2;
	}
	return false;
}

<*
 Whether or not the curve intersects the given rectangle (Rust: `Cubic::intersects_rect`).

 **NOTE**: Currently, this does a brute-force search along a `flatten`ned curve. Eventually we should implement a more
 efficient approach, however this should be plenty efficient for simple edge selection (the main use-case for this
 method).
*>
fn bool Cubic.intersects_rect(&self, float distance_per_point, Rect rect)
{
	if (!rect.intersects(self.max_bounds())) return false;
	if (rect.contains(self.from) || rect.contains(self.to)) return true;
	Pos2 lt = rect.left_top();
	Pos2 lb = rect.left_bottom();
	Pos2 rt = rect.right_top();
	Pos2 rb = rect.right_bottom();
	return self.intersects_line(distance_per_point, lt, rt) || self.intersects_line(distance_per_point, rt, rb)
		|| self.intersects_line(distance_per_point, rb, lb);
}

<* The path's piecewise cubic segments (Rust: `Path::segments`). *>
fn Cubic[] Path.segments(&self) => self.segments_;

<* Release the segments. *>
fn void Path.free(&self)
{
	if (self.segments_.ptr && self.allocator) alloc::free(self.allocator, self.segments_);
	self.segments_ = {};
}

<* The bounds of the control points of all segments, which contain the whole path (Rust: `pub(crate) Path::max_bounds`). *>
fn Rect Path.max_bounds(&self)
{
	Rect r = rect::NOTHING;
	foreach (&seg : self.segments_) r = r.union_(seg.max_bounds());
	return r;
}

<*
 Flatten the path into a list of points, ready to draw a polyline (Rust: `Path::flatten`, an iterator; here the points
 are allocated with `allocator`).

 See `Cubic.flatten`. Joint points shared by consecutive segments are emitted once.
*>
fn Pos2[] Path.flatten(&self, float distance_per_point, Allocator allocator = tmem)
{
	sz total = 0;
	foreach (i, &seg : self.segments_) total += seg.flatten_segments(distance_per_point) + (i == 0 ? 1 : 0);
	Pos2[] pts = alloc::new_array(allocator, Pos2, total);
	sz n = 0;
	foreach (i, &seg : self.segments_)
	{
		sz samples = seg.flatten_segments(distance_per_point);
		for (sz ix = i == 0 ? 0 : 1; ix <= samples; ix++) pts[n++] = seg.sample((float)ix / (float)samples);
	}
	return pts;
}

<* Find the approximate closest point on the path to the given point (Rust: `Path::closest_point`). See `Cubic.closest_point`. *>
fn Pos2 Path.closest_point(&self, float distance_per_point, Pos2 target)
{
	bool found = false;
	Pos2 best = pos2::ZERO;
	foreach (&seg : self.segments_)
	{
		Pos2 p = seg.closest_point(distance_per_point, target);
		// Rust's `min_by` keeps the first of equal elements.
		if (!found || total_cmp(p.distance_sq(target), best.distance_sq(target)) < 0)
		{
			best = p;
			found = true;
		}
	}
	return best;
}

<* Whether or not the path intersects the given rectangle (Rust: `Path::intersects_rect`). See `Cubic.intersects_rect`. *>
fn bool Path.intersects_rect(&self, float distance_per_point, Rect rect)
{
	foreach (&seg : self.segments_)
	{
		if (seg.intersects_rect(distance_per_point, rect)) return true;
	}
	return false;
}

<* The stops of a path: its ends with the waypoints between, less any stop that repeats the one before (tmem). *>
fn Pos2[] stops(Pos2 from, Pos2[] waypoints, Pos2 to)
{
	Pos2[] out = mem::temp_array(Pos2, waypoints.len + 2);
	sz n = 0;
	out[n++] = from;
	foreach (w : waypoints)
	{
		if (w != out[n - 1]) out[n++] = w;
	}
	if (to != out[n - 1]) out[n++] = to;
	return out[:n];
}

<* `points` without repeats, nor the points that lie on a straight line between their neighbours (tmem). *>
fn Pos2[] straighten(Pos2[] points)
{
	Pos2[] out = mem::temp_array(Pos2, points.len);
	sz n = 0;
	foreach (p : points)
	{
		if (n > 0 && out[n - 1].distance(p) <= F32_EPSILON) continue;
		if (n >= 2)
		{
			Pos2 a = out[n - 2];
			Pos2 b = out[n - 1];
			if ((b - a).normalized().dot((p - b).normalized()) > 1.0f - 1e-4f) n--;
		}
		out[n++] = p;
	}
	return out[:n];
}

fn bool rect_intersects_line(Rect r, Pos2 a, Pos2 b) @private
{
	if (!r.intersects(rect::from_two_pos(a, b))) return false;
	if (r.contains(a) || r.contains(b)) return true;
	Pos2 lt = r.left_top();
	Pos2 lb = r.left_bottom();
	Pos2 rt = r.right_top();
	Pos2 rb = r.right_bottom();
	return lines_intersect(lt, rt, a, b) || lines_intersect(rt, rb, a, b) || lines_intersect(rb, lb, a, b);
}

fn float tri_area(Pos2 a, Pos2 b, Pos2 c) @private => (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y);

<* Whether or not the line `a1 -> a2` intersects the line `b1 -> b2`. *>
fn bool lines_intersect(Pos2 a1, Pos2 a2, Pos2 b1, Pos2 b2) @private
{
	float t1 = tri_area(a1, a2, b1);
	float t2 = tri_area(a1, a2, b2);
	bool res1 = (t1 > 0.0f) != (t2 > 0.0f) && !(t1 == 0.0f && t2 == 0.0f);
	t1 = tri_area(b1, b2, a1);
	t2 = tri_area(b1, b2, a2);
	bool res2 = (t1 > 0.0f) != (t2 > 0.0f) && !(t1 == 0.0f && t2 == 0.0f);
	return res1 && res2;
}

<*
 The handle length of a curve segment, given the segment's chord (the vector from its start to its end), for
 `path::curve_via` (Rust: `impl Fn(egui::Vec2) -> f32`).
*>
alias HandleFn = fn float(Vec2 chord, void* user);

<* Constructors and constants of `Cubic` (Rust: `impl Cubic`). *>
module egui_graph::cubic;
import egui_graph, emath, std::math @norecurse;

<* Maximum proportion of the socket-to-socket distance used for control points (Rust: `pub(crate) Cubic::MAX_CURVATURE_FACTOR`). *>
const float MAX_CURVATURE_FACTOR = 0.5f;
<* Default normalized curvature value (Rust: `Cubic::DEFAULT_CURVATURE`). *>
const float DEFAULT_CURVATURE = 0.5f;

<*
 Construct a cubic curve from the start and end points (and normals) of an edge (Rust: `Cubic::from_edge_points`).

 The normals of the associated input/output are required in order to determine ctrl points.

 `curvature` is a normalized value in the range `0.0..=1.0`. Internally this maps to a control-point distance factor
 capping the strongest curve at half of the total socket-to-socket distance.
*>
fn Cubic from_edge_points(PosNormal a, PosNormal b, float curvature)
{
	float distance = a.pos.distance(b.pos);
	float curvature_factor = math::clamp(curvature, 0.0f, 1.0f) * MAX_CURVATURE_FACTOR;
	float ctrl_distance = distance * curvature_factor;
	return { a.pos, a.pos + a.normal * ctrl_distance, b.pos + b.normal * ctrl_distance, b.pos };
}

<* A straight line from `from` to `to` (Rust: `Cubic::line`). *>
fn Cubic line(Pos2 from, Pos2 to)
{
	Vec2 third = (to - from) / 3.0f;
	return { from, from + third, to - third, to };
}

<*
 A quarter circle from `enter` to `leave` that turns about the corner `corner`, where the straight runs into and out of
 the corner meet (Rust: `Cubic::corner`).
*>
fn Cubic corner(Pos2 enter, Pos2 corner, Pos2 leave)
{
	return { enter, enter + (corner - enter) * egui_graph::QUARTER_CIRCLE, leave + (corner - leave) * egui_graph::QUARTER_CIRCLE, leave };
}

<* Constructors of `Path` (Rust: `impl Path`). *>
module egui_graph::path;
import egui_graph, emath, std::math @norecurse, std::collections::list;

<*
 Construct a path from an edge's endpoints (and their socket normals) threaded through the given intermediate
 waypoints, e.g. a corridor route produced by the automatic layout (Rust: `Path::from_edge_points_via`).

 The curve leaves each socket along its normal, exactly as in `cubic::from_edge_points`, and passes through each
 waypoint aligned with the flow axis (derived from the output socket's normal), keeping the curve within the corridor
 the waypoint marks.

 `curvature` is the normalised value described in `cubic::from_edge_points`.
*>
fn Path from_edge_points_via(PosNormal a, Pos2[] waypoints, PosNormal b, float curvature, Allocator allocator = tmem)
{
	float factor = math::clamp(curvature, 0.0f, 1.0f) * cubic::MAX_CURVATURE_FACTOR;
	return curve_via(a, waypoints, b, fn float(Vec2 chord, void* user) => chord.length() * *(float*)user, &factor, allocator);
}

<*
 As `from_edge_points_via`, with each segment's handle length given by `handle` from the segment's chord, the vector
 from its start to its end (Rust: `Path::curve_via`).
*>
fn Path curve_via(PosNormal a, Pos2[] waypoints, PosNormal b, HandleFn handle, void* user = null, Allocator allocator = tmem)
{
	Pos2 from = a.pos;
	Pos2 to = b.pos;
	Pos2[] points = egui_graph::stops(from, waypoints, to);
	if (points.len < 3)
	{
		float len = handle(to - from, user);
		Cubic[] segments = alloc::new_array(allocator, Cubic, 1);
		segments[0] = { from, from + a.normal * len, to + b.normal * len, to };
		return { segments, allocator };
	}
	// Unit travel directions at every point: along the socket normals at the ends, flow-aligned at the waypoints (the
	// output normal points along the flow axis).
	Vec2 flow = a.normal;
	sz n = points.len;
	Vec2[] tangents = mem::temp_array(Vec2, n);
	tangents[0] = a.normal;
	for (sz i = 1; i < n - 1; i++)
	{
		Vec2 chord = points[i + 1] - points[i - 1];
		Vec2 along = flow * chord.dot(flow);
		Vec2 dir;
		if (along.length_sq() > egui_graph::F32_EPSILON)
		{
			dir = along;
		}
		else if (chord.length_sq() > egui_graph::F32_EPSILON)
		{
			dir = chord;
		}
		else
		{
			dir = flow;
		}
		tangents[i] = dir.normalized();
	}
	tangents[n - 1] = -b.normal;
	// One cubic per consecutive pair, sharing tangents at the joints for a C1-continuous curve. Handle lengths follow
	// each segment's own chord, avoiding overshoot on unevenly spaced waypoints.
	Cubic[] segments = alloc::new_array(allocator, Cubic, n - 1);
	for (sz i = 0; i < n - 1; i++)
	{
		float len = handle(points[i + 1] - points[i], user);
		segments[i] = { points[i], points[i] + tangents[i] * len, points[i + 1] - tangents[i + 1] * len, points[i + 1] };
	}
	return { segments, allocator };
}

<*
 A path of straight runs along and across the flow, through the given intermediate waypoints, with each corner rounded
 to `radius` (Rust: `Path::step_via`).

 Between two stops the path runs along the flow (the output socket's normal), across it at the midpoint, then along it
 again. When the next stop lies behind the last, or too close ahead to turn twice, the path steps out along the flow,
 around to one side, and back in.
*>
fn Path step_via(PosNormal a, Pos2[] waypoints, PosNormal b, float radius, Allocator allocator = tmem)
{
	Pos2 from = a.pos;
	Vec2 flow = a.normal;
	Pos2 to = b.pos;
	radius = math::max(radius, 0.0f);
	Vec2 across = flow.rot90();
	float stub = math::max(2.0f * radius, egui_graph::STEP_STUB);

	// The corners of the run, from stop to stop.
	Pos2[] stops = egui_graph::stops(from, waypoints, to);
	List{Pos2} corners;
	corners.tinit();
	corners.push(from);
	for (sz i = 0; i + 1 < stops.len; i++)
	{
		float pa = stops[i].dot(flow);
		float pc = stops[i].dot(across);
		float qa = stops[i + 1].dot(flow);
		float qc = stops[i + 1].dot(across);
		if (qa - pa >= 2.0f * stub)
		{
			float mid = (pa + qa) / 2.0f;
			corners.push(flow * mid + across * pc);
			corners.push(flow * mid + across * qc);
		}
		else
		{
			float side = math::abs(qc - pc) >= 4.0f * stub ? (pc + qc) / 2.0f : math::max(pc, qc) + 2.0f * stub;
			corners.push(flow * (pa + stub) + across * pc);
			corners.push(flow * (pa + stub) + across * side);
			corners.push(flow * (qa - stub) + across * side);
			corners.push(flow * (qa - stub) + across * qc);
		}
		corners.push(stops[i + 1]);
	}
	Pos2[] cs = egui_graph::straighten(corners.array_view());

	// Straight runs between the corners, each corner a quarter circle.
	List{Cubic} segments;
	segments.tinit();
	Pos2 cursor = cs[0];
	for (sz i = 1; i + 1 < cs.len; i++)
	{
		Pos2 prev = cs[i - 1];
		Pos2 p = cs[i];
		Pos2 next = cs[i + 1];
		float r = math::min(math::min(radius, prev.distance(p) / 2.0f), next.distance(p) / 2.0f);
		Pos2 enter = p - (p - prev).normalized() * r;
		Pos2 leave = p + (next - p).normalized() * r;
		if (cursor.distance(enter) > egui_graph::F32_EPSILON) segments.push(cubic::line(cursor, enter));
		if (r > egui_graph::F32_EPSILON) segments.push(cubic::corner(enter, p, leave));
		cursor = leave;
	}
	Pos2 last = cs[cs.len - 1];
	if (segments.is_empty() || cursor.distance(last) > egui_graph::F32_EPSILON) segments.push(cubic::line(cursor, last));
	Cubic[] out = alloc::new_array(allocator, Cubic, segments.len());
	foreach (i, s : segments) out[i] = s;
	return { out, allocator };
}
