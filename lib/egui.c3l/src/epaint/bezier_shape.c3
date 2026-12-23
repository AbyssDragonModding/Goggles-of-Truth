<* Bézier curves (Rust: `epaint::shapes::bezier_shape`: `CubicBezierShape`, `QuadraticBezierShape`). *>
module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

<* Called for each point of a flattened curve with its curve parameter `t`; `user` is passed through. *>
alias BezierFlattenFn = fn void(Pos2 p, float t, void* user);

// ---------------------------------------------------------------------------

<*
 A cubic Bézier curve (https://en.wikipedia.org/wiki/B%C3%A9zier_curve).

 See also `QuadraticBezierShape`.
*>
struct CubicBezierShape
{
	<*
	 The first point is the starting point and the last one is the ending point of the curve.
	 The middle points are the control points.
	*>
	Pos2[4] points;
	bool closed;
	Color32 fill;
	PathStroke stroke;
}

<* Transform the curve with the given transform. *>
fn CubicBezierShape CubicBezierShape.transform(&self, RectTransform* transform)
{
	CubicBezierShape s = *self;
	foreach (&p : s.points) *p = transform.transform_pos(*p);
	return s;
}

<*
 Convert the curve to one or two `PathShape`s (allocated with `allocator`). When the curve is closed and
 crosses its base line, it is converted into two shapes; otherwise one.
 `tolerance` (NaN = default `|p0.x - p3.x| * 0.001`) controls the max distance between the curve and the flattened line,
 `epsilon` (NaN = default `1e-5`) is used when comparing floats (Rust: `Option<f32>`s).
*>
fn PathShape[] CubicBezierShape.to_path_shapes(&self, float tolerance = float::nan, float epsilon = float::nan, Allocator allocator = tmem)
{
	Pos2[][] points_vec = self.flatten_closed(tolerance, epsilon, allocator);
	PathShape[] shapes = alloc::new_array(allocator, PathShape, points_vec.len);
	foreach (i, points : points_vec) shapes[i] = { points, self.closed, self.fill, self.stroke };
	return shapes;
}

<*
 The visual bounding rectangle (includes stroke width).
*>
fn Rect CubicBezierShape.visual_bounding_rect(&self)
{
	if (self.fill.same_as(color32::TRANSPARENT) && self.stroke.is_empty()) return rect::NOTHING;
	return self.logical_bounding_rect().expand(self.stroke.width * 0.5f);
}

<* Logical bounding rectangle (ignoring stroke width). *>
fn Rect CubicBezierShape.logical_bounding_rect(&self)
{
	Pos2[4] p = self.points;
	Rect r = { { math::min(p[0].x, p[3].x), math::min(p[0].y, p[3].y) }, { math::max(p[0].x, p[3].x), math::max(p[0].y, p[3].y) } };
	float[2] ts;
	sz n = cubic_local_extrema(p[0].x, p[1].x, p[2].x, p[3].x, &ts);
	for (sz i = 0; i < n; i++) r.extend_with_x(self.sample(ts[i]).x);
	n = cubic_local_extrema(p[0].y, p[1].y, p[2].y, p[3].y, &ts);
	for (sz i = 0; i < n; i++) r.extend_with_y(self.sample(ts[i]).y);
	return r;
}

<*
 Split the original cubic curve into a new one within the range `[t_start, t_end]`
 (Rust: `split_range(t_range: Range<f32>)`).

 @require 0.0f <= t_start && t_end <= 1.0f && t_start <= t_end : "range should be in [0.0,1.0]"
*>
fn CubicBezierShape CubicBezierShape.split_range(&self, float t_start, float t_end)
{
	Pos2 from = self.sample(t_start);
	Pos2 to = self.sample(t_end);
	QuadraticBezierShape q = { { self.points[1] - self.points[0], self.points[2] - self.points[1], self.points[3] - self.points[2] }, self.closed, self.fill, self.stroke };
	float delta_t = t_end - t_start;
	Pos2 ctrl1 = from + q.sample(t_start) * delta_t;
	Pos2 ctrl2 = to - q.sample(t_end) * delta_t;
	return { { from, ctrl1, ctrl2, to }, self.closed, self.fill, self.stroke };
}

<*
 The number of quadratic Bézier segments needed to approximate this cubic one within `tolerance`
 (from lyon_geom, derived by Raph Levien).
 @require tolerance > 0.0f : "the tolerance should be positive"
*>
fn uint CubicBezierShape.num_quadratics(&self, float tolerance)
{
	Pos2[4] p = self.points;
	float x = p[0].x - 3.0f * p[1].x + 3.0f * p[2].x - p[3].x;
	float y = p[0].y - 3.0f * p[1].y + 3.0f * p[2].y - p[3].y;
	float err = x * x + y * y;
	return (uint)math::max(math::ceil(math::pow(err / (432.0f * tolerance * tolerance), 1.0f / 6.0f)), 1.0f);
}

<*
 Find the t value (if any) in the open interval `(epsilon, 1 - epsilon)`
 where the curve crosses its base line, i.e. the line from P0 to P3.

 If the curve only touches the base line at its end points (t = 0 and t = 1),
 the "fill" is simple since the curve is convex, and there is no result.
 If the curve crosses the base line once more in between,
 that t is returned so the curve can be split into two curves (`0.0..t` and `t..1.0`).

 The (scaled) signed distance from the base line is
 `f(t) = cross(B(t) - P0, P3 - P0)`, which is a cubic polynomial in t:
 ```
 B(t) - P0 = (P3 - 3*P2 + 3*P1 - P0)*t^3 + (3*P2 - 6*P1 + 3*P0)*t^2 + (3*P1 - 3*P0)*t
 f(t) = a*t^3 + b*t^2 + c*t, where:
 a = cross(P3 - 3*P2 + 3*P1 - P0, P3 - P0)
 b = cross(3*P2 - 6*P1 + 3*P0, P3 - P0)
 c = cross(3*P1 - 3*P0, P3 - P0)
 ```
 Since `f(0) = 0` and `f(1) = cross(P3 - P0, P3 - P0) = 0`, we have `b = -(a + c)`, so
 `f(t) = a*t*(t - 1)*(t - c/a)`, and the only interesting root is `t = c/a`.

 @return? NOT_FOUND : "the curve does not cross its base line in between"
*>
fn float? CubicBezierShape.find_cross_t(&self, float epsilon)
{
	Pos2 p0 = self.points[0];
	Pos2 p1 = self.points[1];
	Pos2 p2 = self.points[2];
	Pos2 p3 = self.points[3];
	float a = (p3.x - 3.0f * p2.x + 3.0f * p1.x - p0.x) * (p3.y - p0.y) - (p3.y - 3.0f * p2.y + 3.0f * p1.y - p0.y) * (p3.x - p0.x);
	float c = 3.0f * ((p1.x - p0.x) * (p3.y - p0.y) - (p1.y - p0.y) * (p3.x - p0.x));
	// If a == 0 we get inf or NaN, which fails the range check below.
	float t = c / a;
	if (epsilon < t && t < 1.0f - epsilon) return t;
	return NOT_FOUND~;
}

<*
 Calculate the point (x, y) at `t` based on the cubic Bézier curve equation.
 `t` is in [0.0, 1.0].
 See https://en.wikipedia.org/wiki/B%C3%A9zier_curve#Cubic_B.C3.A9zier_curves

 @require t >= 0.0f && t <= 1.0f : "the sample value should be in [0.0,1.0]"
*>
fn Pos2 CubicBezierShape.sample(&self, float t)
{
	float h = 1.0f - t;
	float a = t * t * t;
	float b = 3.0f * t * t * h;
	float c = 3.0f * t * h * h;
	float d = h * h * h;
	return self.points[3] * a + self.points[2] * b + self.points[1] * c + self.points[0] * d;
}

<*
 Find a set of points that approximate the cubic Bézier curve (allocated with `allocator`).
 The number of points is determined by `tolerance` (NaN = default `|p0.x - p3.x| * 0.001`).
 The points may not be evenly distributed in the range [0.0, 1.0] (t value).
*>
fn Pos2[] CubicBezierShape.flatten(&self, float tolerance = float::nan, Allocator allocator = tmem)
{
	if (math::is_nan(tolerance)) tolerance = math::abs(self.points[0].x - self.points[3].x) * 0.001f;
	List{Pos2} result;
	result.init(allocator);
	result.push(self.points[0]);
	self.for_each_flattened_with_t(tolerance, &push_point, &result);
	return result.array_view();
}

fn void push_point(Pos2 p, float t, void* user) @private => ((List{Pos2}*)user).push(p);

<*
 Find a set of points that approximate the cubic Bézier curve (allocated with `allocator`).
 The number of points is determined by `tolerance` (NaN = default `|p0.x - p3.x| * 0.001`).
 The points may not be evenly distributed in the range [0.0, 1.0] (t value).

 This checks whether the curve crosses the base line when `closed` is true: the result then stores
 the two closed areas in two separate point lists, otherwise there is one list.
 `epsilon` (NaN = default `1e-5`) is used to compare float values.
*>
fn Pos2[][] CubicBezierShape.flatten_closed(&self, float tolerance = float::nan, float epsilon = float::nan, Allocator allocator = tmem)
{
	if (math::is_nan(tolerance)) tolerance = math::abs(self.points[0].x - self.points[3].x) * 0.001f;
	if (math::is_nan(epsilon)) epsilon = 1.0e-5f;
	FlattenClosed st = { .curve = self };
	st.first_half.init(allocator);
	st.second_half.init(allocator);
	st.first_half.push(self.points[0]);
	float? cross = self.find_cross_t(epsilon);
	if (try c = cross && self.closed)
	{
		st.cross = c;
		self.for_each_flattened_with_t(tolerance, &flatten_closed_split, &st);
	}
	else
	{
		self.for_each_flattened_with_t(tolerance, &push_point, &st.first_half);
	}
	sz n = st.second_half.len() > 0 ? 2 : 1;
	Pos2[][] result = alloc::new_array(allocator, Pos2[], n);
	result[0] = st.first_half.array_view();
	if (n == 2) result[1] = st.second_half.array_view();
	return result;
}

struct FlattenClosed @private
{
	CubicBezierShape* curve;
	float cross;
	bool flipped;
	List{Pos2} first_half;
	List{Pos2} second_half;
}

fn void flatten_closed_split(Pos2 p, float t, void* user) @private
{
	FlattenClosed* st = user;
	if (t < st.cross)
	{
		st.first_half.push(p);
		return;
	}
	if (!st.flipped)
	{
		// When just crossed the base line: the cross point ends the first half and starts the second.
		st.flipped = true;
		Pos2 cross_point = st.curve.sample(st.cross);
		st.first_half.push(cross_point);
		st.second_half.push(cross_point);
	}
	st.second_half.push(p);
}

<* Iterates through the curve invoking `callback` at each point of the flattened curve (from lyon_geom). *>
fn void CubicBezierShape.for_each_flattened_with_t(&self, float tolerance, BezierFlattenFn callback, void* user = null)
{
	float quadratics_tolerance = tolerance * 0.2f;
	float flattening_tolerance = tolerance * 0.8f;
	uint n = self.num_quadratics(quadratics_tolerance);
	float step = 1.0f / (float)n;
	SubFlatten sub = { .callback = callback, .user = user, .step = step };
	for (uint i = 0; i + 1 < n; i++)
	{
		float t1 = sub.t0 + step;
		QuadraticBezierShape quadratic = single_curve_approximation(self.split_range(sub.t0, t1));
		quadratic.for_each_flattened_with_t(flattening_tolerance, &sub_flatten, &sub);
		sub.t0 = t1;
	}
	// Do the last step manually to make sure we finish at t = 1.0 exactly.
	QuadraticBezierShape quadratic = single_curve_approximation(self.split_range(sub.t0, 1.0f));
	quadratic.for_each_flattened_with_t(flattening_tolerance, &sub_flatten, &sub);
}

struct SubFlatten @private
{
	BezierFlattenFn callback;
	void* user;
	float t0;
	float step;
}

fn void sub_flatten(Pos2 p, float t_sub, void* user) @private
{
	SubFlatten* s = user;
	s.callback(p, s.t0 + s.step * t_sub, s.user);
}

fn QuadraticBezierShape single_curve_approximation(CubicBezierShape curve) @private
{
	float c1_x = (curve.points[1].x * 3.0f - curve.points[0].x) * 0.5f;
	float c1_y = (curve.points[1].y * 3.0f - curve.points[0].y) * 0.5f;
	float c2_x = (curve.points[2].x * 3.0f - curve.points[3].x) * 0.5f;
	float c2_y = (curve.points[2].y * 3.0f - curve.points[3].y) * 0.5f;
	Pos2 c = { (c1_x + c2_x) * 0.5f, (c1_y + c2_y) * 0.5f };
	return { { curve.points[0], c, curve.points[3] }, curve.closed, curve.fill, curve.stroke };
}

<* Constructors of `CubicBezierShape` (Rust: `CubicBezierShape::...`). *>
module epaint::cubic_bezier_shape;
import epaint, emath, ecolor;

<*
 Creates a cubic Bézier curve based on 4 points and stroke.

 The first point is the starting point and the last one is the ending point of the curve.
 The middle points are the control points.
 Use `path_stroke::from(stroke)` to pass a `Stroke`.
*>
fn CubicBezierShape from_points_stroke(Pos2[4] points, bool closed, Color32 fill, PathStroke stroke) => { points, closed, fill, stroke };

// ---------------------------------------------------------------------------

module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

<*
 A quadratic Bézier curve (https://en.wikipedia.org/wiki/B%C3%A9zier_curve).

 See also `CubicBezierShape`.
*>
struct QuadraticBezierShape
{
	<*
	 The first point is the starting point and the last one is the ending point of the curve.
	 The middle point is the control point.
	*>
	Pos2[3] points;
	bool closed;
	Color32 fill;
	PathStroke stroke;
}

<* Transform the curve with the given transform. *>
fn QuadraticBezierShape QuadraticBezierShape.transform(&self, RectTransform* transform)
{
	QuadraticBezierShape s = *self;
	foreach (&p : s.points) *p = transform.transform_pos(*p);
	return s;
}

<*
 Convert the quadratic Bézier curve to one `PathShape` (points allocated with `allocator`).
 The `tolerance` is used to control the max distance between the curve and the base line (see `flatten`).
*>
fn PathShape QuadraticBezierShape.to_path_shape(&self, float tolerance = float::nan, Allocator allocator = tmem)
	=> { self.flatten(tolerance, allocator), self.closed, self.fill, self.stroke };

<* The visual bounding rectangle (includes stroke width). *>
fn Rect QuadraticBezierShape.visual_bounding_rect(&self)
{
	if (self.fill.same_as(color32::TRANSPARENT) && self.stroke.is_empty()) return rect::NOTHING;
	return self.logical_bounding_rect().expand(self.stroke.width * 0.5f);
}

<* Logical bounding rectangle (ignoring stroke width). *>
fn Rect QuadraticBezierShape.logical_bounding_rect(&self)
{
	Pos2[3] p = self.points;
	Rect r = { { math::min(p[0].x, p[2].x), math::min(p[0].y, p[2].y) }, { math::max(p[0].x, p[2].x), math::max(p[0].y, p[2].y) } };
	if (try t = quadratic_local_extremum(p[0].x, p[1].x, p[2].x)) r.extend_with_x(self.sample(t).x);
	if (try t = quadratic_local_extremum(p[0].y, p[1].y, p[2].y)) r.extend_with_y(self.sample(t).y);
	return r;
}

<*
 Calculate the point (x, y) at `t` based on the quadratic Bézier curve equation.
 `t` is in [0.0, 1.0].
 See https://en.wikipedia.org/wiki/B%C3%A9zier_curve#Quadratic_B.C3.A9zier_curves

 @require t >= 0.0f && t <= 1.0f : "the sample value should be in [0.0,1.0]"
*>
fn Pos2 QuadraticBezierShape.sample(&self, float t)
{
	float h = 1.0f - t;
	return self.points[2] * (t * t) + self.points[1] * (2.0f * t * h) + self.points[0] * (h * h);
}

<*
 Find a set of points that approximate the quadratic Bézier curve (allocated with `allocator`).
 The number of points is determined by `tolerance` (NaN = default `|p0.x - p2.x| * 0.001`).
 The points may not be evenly distributed in the range [0.0, 1.0] (t value).
*>
fn Pos2[] QuadraticBezierShape.flatten(&self, float tolerance = float::nan, Allocator allocator = tmem)
{
	if (math::is_nan(tolerance)) tolerance = math::abs(self.points[0].x - self.points[2].x) * 0.001f;
	List{Pos2} result;
	result.init(allocator);
	result.push(self.points[0]);
	self.for_each_flattened_with_t(tolerance, &push_point, &result);
	return result.array_view();
}

<*
 Compute a flattened approximation of the curve, invoking `callback` at each step
 (the start point is not included).

 The callback takes the point and corresponding curve parameter at each step.

 This implements the algorithm described by Raph Levien at
 https://raphlinus.github.io/graphics/curves/2019/12/23/flatten-quadbez.html (via lyon_geom).
*>
fn void QuadraticBezierShape.for_each_flattened_with_t(&self, float tolerance, BezierFlattenFn callback, void* user = null)
{
	FlatteningParameters params = flattening_parameters(self, tolerance);
	if (params.is_point) return;
	uint count = (uint)params.count;
	for (uint index = 1; index < count; index++)
	{
		float t = params.t_at_iteration((float)index);
		callback(self.sample(t), t, user);
	}
	callback(self.sample(1.0f), 1.0f, user);
}

<* Constructors of `QuadraticBezierShape` (Rust: `QuadraticBezierShape::...`). *>
module epaint::quadratic_bezier_shape;
import epaint, emath, ecolor;

<*
 Create a new quadratic Bézier shape based on the 3 points and stroke.

 The first point is the starting point and the last one is the ending point of the curve.
 The middle point is the control point.
 The points should be in the order [start, control, end].
 Use `path_stroke::from(stroke)` to pass a `Stroke`.
*>
fn QuadraticBezierShape from_points_stroke(Pos2[3] points, bool closed, Color32 fill, PathStroke stroke) => { points, closed, fill, stroke };

// ---------------------------------------------------------------------------

module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

struct FlatteningParameters @private
{
	float count;
	float integral_from;
	float integral_step;
	float inv_integral_from;
	float div_inv_integral_diff;
	bool is_point;
}

fn FlatteningParameters flattening_parameters(QuadraticBezierShape* curve, float tolerance) @private
{
	// Map the quadratic bézier segment to y = x^2 parabola.
	Pos2 from = curve.points[0];
	Pos2 ctrl = curve.points[1];
	Pos2 to = curve.points[2];
	float ddx = 2.0f * ctrl.x - from.x - to.x;
	float ddy = 2.0f * ctrl.y - from.y - to.y;
	float cross = (to.x - from.x) * ddy - (to.y - from.y) * ddx;
	float inv_cross = 1.0f / cross;
	float parabola_from = ((ctrl.x - from.x) * ddx + (ctrl.y - from.y) * ddy) * inv_cross;
	float parabola_to = ((to.x - ctrl.x) * ddx + (to.y - ctrl.y) * ddy) * inv_cross;
	// Note, scale can be NaN, for example with straight lines; then the count is set to zero below.
	float scale = math::abs(cross) / (math::sqrt(ddx * ddx + ddy * ddy) * math::abs(parabola_to - parabola_from));
	float integral_from = approx_parabola_integral(parabola_from);
	float integral_to = approx_parabola_integral(parabola_to);
	float integral_diff = integral_to - integral_from;
	float inv_integral_from = approx_parabola_inv_integral(integral_from);
	float inv_integral_to = approx_parabola_inv_integral(integral_to);
	float div_inv_integral_diff = 1.0f / (inv_integral_to - inv_integral_from);
	float count = math::ceil(0.5f * math::abs(integral_diff) * math::sqrt(scale / tolerance));
	bool is_point = false;
	// If count is NaN the curve can be approximated by a single straight line or a point.
	if (!math::is_finite(count))
	{
		count = 0.0f;
		is_point = math::sqrt((to.x - from.x) * (to.x - from.x) + (to.y - from.y) * (to.y - from.y)) < tolerance * tolerance;
	}
	return { count, integral_from, integral_diff / count, inv_integral_from, div_inv_integral_diff, is_point };
}

<* Internal: the curve parameter `t` at the given flattening iteration. *>
fn float FlatteningParameters.t_at_iteration(&self, float iteration)
{
	float u = approx_parabola_inv_integral(self.integral_from + self.integral_step * iteration);
	return (u - self.inv_integral_from) * self.div_inv_integral_diff;
}

<*
 Compute an approximation to integral (1 + 4x^2) ^ -0.25 dx, used in the flattening code.
*>
fn float approx_parabola_integral(float x) @private
{
	const float D = 0.67f;
	return x / (1.0f - D + math::sqrt(math::sqrt(D * D * D * D + 0.25f * x * x)));
}

<* Approximate inverse of `approx_parabola_integral`. *>
fn float approx_parabola_inv_integral(float x) @private
{
	const float B = 0.39f;
	return x * (1.0f - B + math::sqrt(B * B + 0.25f * x * x));
}

<*
 The local extremum of a 1D quadratic Bézier in (0, 1), if any.
 @return? NOT_FOUND
*>
fn float? quadratic_local_extremum(float p0, float p1, float p2) @private
{
	// p'(t) = (p1 - p0) + 2(p2 - 2p1 + p0)t
	float a = p2 - 2.0f * p1 + p0;
	if (a == 0.0f) return NOT_FOUND~;
	float t = (p0 - p1) / a;
	if (t > 0.0f && t < 1.0f) return t;
	return NOT_FOUND~;
}

<* The local extrema of a 1D cubic Bézier in [0, 1] written to `out`; returns how many. *>
fn sz cubic_local_extrema(float p0, float p1, float p2, float p3, float[2]* out) @private
{
	// B'(t) = 3(1-t)^2(p1-p0) + 6(1-t)t(p2-p1) + 3t^2(p3-p2) = a t^2 + b t + c
	float a = 3.0f * (p3 + 3.0f * (p1 - p2) - p0);
	float b = 6.0f * (p2 - 2.0f * p1 + p0);
	float c = 3.0f * (p1 - p0);
	sz n = 0;
	if (a == 0.0f)
	{
		// linear situation
		if (b != 0.0f)
		{
			float t = -c / b;
			if (t <= 1.0f && t >= 0.0f) (*out)[n++] = t;
		}
		return n;
	}
	float discr = b * b - 4.0f * a * c;
	if (discr < 0.0f) return 0; // no real solution
	if (discr == 0.0f)
	{
		float t = -b / (2.0f * a);
		if (t <= 1.0f && t >= 0.0f) (*out)[n++] = t;
		return n;
	}
	discr = math::sqrt(discr);
	float t1 = (-b - discr) / (2.0f * a);
	float t2 = (-b + discr) / (2.0f * a);
	if (t1 <= 1.0f && t1 >= 0.0f) (*out)[n++] = t1;
	if (t2 <= 1.0f && t2 >= 0.0f) (*out)[n++] = t2;
	return n;
}
