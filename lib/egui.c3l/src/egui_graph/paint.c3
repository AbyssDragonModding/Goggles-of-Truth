<*
 Geometry helpers for painting edge paths in custom ways, e.g. as multiple parallel strands via `parallel_polylines`
 (Rust: `egui_graph::paint`, src/paint.rs).

 Dashed and dotted painting need no helpers here - see `egui::Shape::dashed_line` and friends, which accept the same
 point lists (dotted lines are dashed lines with a dash length close to the stroke width).
*>
module egui_graph::paint;
import emath, std::math @norecurse, std::collections::list;

<* One tick of `hatch_marks`: `[start, end]` (Rust: `[egui::Pos2; 2]`). *>
alias Tick = Pos2[2];

<*
 Offset every point of a polyline perpendicular to its local direction (Rust: `offset_polyline`).

 The local direction at a point is the average of its adjacent segment directions (the segment direction itself at
 the endpoints). A positive `offset` displaces along that direction rotated 90 degrees counter-clockwise (in egui's
 y-down space).

 Degenerate inputs are returned unchanged: fewer than two points, a zero `offset`, or points whose local direction
 vanishes (coincident neighbours, hairpin corners) keep their position. The result is always a new slice from
 `allocator`.
*>
fn Pos2[] offset_polyline(Pos2[] points, float offset, Allocator allocator = tmem)
{
	Pos2[] out = alloc::new_array(allocator, Pos2, points.len);
	if (offset == 0.0f || points.len < 2)
	{
		out[..] = points[..];
		return out;
	}
	foreach (i, p : points)
	{
		Vec2 d;
		if (i > 0 && i + 1 < points.len)
		{
			d = ((p - points[i - 1]).normalized() + (points[i + 1] - p).normalized()).normalized();
		}
		else if (i + 1 < points.len)
		{
			d = (points[i + 1] - p).normalized();
		}
		else
		{
			d = (p - points[i - 1]).normalized();
		}
		Vec2 perp = { -d.y, d.x };
		out[i] = p + perp * offset;
	}
	return out;
}

<*
 `n` parallel polylines centred on `points`, adjacent strands `spacing` apart (strand `i` is `offset_polyline` by
 `(i - (n - 1) / 2) * spacing`) (Rust: `parallel_polylines`).

 `n = 1` yields the input polyline unchanged. `n = 0` yields no polylines. The strands and the outer slice are
 allocated with `allocator`.
*>
fn Pos2[][] parallel_polylines(Pos2[] points, sz n, float spacing, Allocator allocator = tmem)
{
	Pos2[][] out = alloc::new_array(allocator, Pos2[], n);
	for (sz i = 0; i < n; i++)
	{
		float offset = ((float)i - ((float)n - 1.0f) * 0.5f) * spacing;
		out[i] = offset_polyline(points, offset, allocator);
	}
	return out;
}

<*
 Short tick marks crossing `points` at every `spacing` graph units, for a striped-cord look (Rust: `hatch_marks`).
 Each tick is `length` long, centred on the path and leaning `lean` radians off perpendicular (`0.0` is a square tick;
 positive tilts toward the path's direction of travel for a forward slash).

 Returns one `[start, end]` segment per tick. The first tick sits half a `spacing` in, so ticks never crowd the
 sockets. Degenerate inputs (fewer than two points, non-positive `spacing`) yield no ticks.
*>
fn Tick[] hatch_marks(Pos2[] points, float spacing, float length, float lean, Allocator allocator = tmem)
{
	if (points.len < 2 || spacing <= 0.0f) return {};
	List{Tick} ticks;
	ticks.init(tmem);
	float half = length * 0.5f;
	float sin = math::sin(lean);
	float cos = math::cos(lean);
	float acc = 0.0f;
	float next = spacing * 0.5f;
	for (sz i = 0; i + 1 < points.len; i++)
	{
		Pos2 a = points[i];
		Pos2 b = points[i + 1];
		Vec2 seg = b - a;
		float seg_len = seg.length();
		if (seg_len <= (float)math::FLOAT_EPSILON) continue;
		Vec2 dir = seg / seg_len;
		// The tick direction: the path normal (90 deg CCW), leaned toward the travel direction by `lean`.
		Vec2 perp = { -dir.y, dir.x };
		Vec2 tick = perp * cos + dir * sin;
		while (next <= acc + seg_len)
		{
			Pos2 center = a + seg * ((next - acc) / seg_len);
			ticks.push({ center - tick * half, center + tick * half });
			next += spacing;
		}
		acc += seg_len;
	}
	Tick[] out = alloc::new_array(allocator, Tick, ticks.len());
	foreach (i, t : ticks) out[i] = t;
	return out;
}
