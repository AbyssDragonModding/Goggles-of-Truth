<*
 Plot data (egui_plot/src/data.rs): `PlotPoints`, either a slice of points or a `y = f(x)` generator.

   PlotPoints pts = egui_plot::plot_points::from_explicit_callback(
       fn double(double x, void* u) => math::sin(x), null, -double::inf, double::inf, 512);   // sampled lazily
   plot_ui.line(egui_plot::line::new("sine", pts));
*>
module egui_plot;
import egui, emath, std::math @norecurse;

<* A `y = f(x)` callback. Rust: `Fn(f64) -> f64`. *>
alias ExplicitFn = fn double(double x, void* user);
<* A `(x, y) = f(t)` callback. Rust: `Fn(f64) -> (f64, f64)`. *>
alias ParametricFn = fn PlotPoint(double t, void* user);

<* A function `y = f(x)` with a (possibly infinite) x range and a number of points. Rust: `ExplicitGenerator`. *>
struct ExplicitGenerator
{
	ExplicitFn function;  // the function
	void* user;  // passed to `function`
	double[2] x_range;  // `{ start, end }`, may be infinite
	usz points;  // number of points to generate
}

<* A few samples of the function, to estimate its bounds. *>
fn PlotBounds ExplicitGenerator.estimate_bounds(&self)
{
	PlotBounds bounds = NOTHING;
	double min_x = self.x_range[0];
	double max_x = self.x_range[1];
	bool finite = is_finite_f64(min_x) && is_finite_f64(max_x);
	const int N = 8;
	double[N + 3] xs;
	usz n = 0;
	xs[n++] = min_x;
	xs[n++] = max_x;
	if (finite)
	{
		for (int i = 1; i < N; i++) xs[n++] = min_x + (max_x - min_x) * ((double)i / (double)(N - 1));
	}
	else
	{
		for (int i = -1; i <= 1; i++) if (min_x <= (double)i && (double)i <= max_x) xs[n++] = (double)i;
	}
	foreach (x : xs[:n])
	{
		// avoid infinities, as we cannot auto-bound on them!
		if (is_finite_f64(x)) bounds.extend_with_x(x);
		double y = self.function(x, self.user);
		if (is_finite_f64(y)) bounds.extend_with_y(y);
	}
	return bounds;
}

<*
 Many `PlotPoint`s: a slice (not owned; keep it alive for the frame) or a generator. Rust: `PlotPoints`
 (`Owned` / `Borrowed` / `Generator`). A generator's points are produced by `generate_points` (the plot calls it
 with its visible x range) into the frame allocator, and the generator is kept so it can run again.
*>
struct PlotPoints
{
	PlotPoint[] points_;  // the points (generated ones for a generator)
	bool has_generator;  // is `generator` set
	ExplicitGenerator generator;
}

<* The points (empty for a generator that has not run yet). Rust: `PlotPoints::points`. *>
fn PlotPoint[] PlotPoints.points(&self) => self.points_;
<* Number of points available now. *>
fn usz PlotPoints.len(&self) => self.points_.len;
<* True if there are no points and no function to generate any. Rust: `PlotPoints::is_empty`. *>
fn bool PlotPoints.is_empty(&self) => !self.has_generator && self.points_.len == 0;

<*
 For a generator: sample `points` evenly spaced x values in the intersection of `[x_min, x_max]` with the
 generator's range, allocated with `allocator`. Rust: `PlotPoints::generate_points`.
*>
fn void PlotPoints.generate_points(&self, double x_min, double x_max, Allocator allocator = tmem)
{
	if (!self.has_generator) return;
	ExplicitGenerator* g = &self.generator;
	double start = math::max(x_min, g.x_range[0]);
	double end = math::min(x_max, g.x_range[1]);
	if (!(start < end) || g.points == 0)
	{
		self.points_ = {};
		return;
	}
	PlotPoint[] out = alloc::alloc_array(allocator, PlotPoint, (sz)g.points);
	double increment = g.points > 1 ? (end - start) / (double)(g.points - 1) : 0.0;
	for (usz i = 0; i < g.points; i++)
	{
		double x = start + (double)i * increment;
		out[i] = { x, g.function(x, g.user) };
	}
	self.points_ = out;
}

<* The bounds of the points (estimated by sampling for a generator). Rust: `PlotPoints::bounds`. *>
fn PlotBounds PlotPoints.bounds(&self)
{
	if (self.has_generator) return self.generator.estimate_bounds();
	PlotBounds bounds = NOTHING;
	foreach (p : self.points_) bounds.extend_with(p);
	return bounds;
}

<* Constructors of `PlotPoints` (Rust: `PlotPoints::...`). *>
module egui_plot::plot_points;
import egui_plot, std::math @norecurse;

<* Points from a slice (borrowed, not copied). Rust: `PlotPoints::new` / `From<&[PlotPoint]>`. *>
fn PlotPoints new(PlotPoint[] points) => { .points_ = points };

<* Points from `[x, y]` pairs, copied with `allocator`. Rust: `PlotPoints::new(Vec<[f64; 2]>)`. *>
fn PlotPoints from_xy(double[2][] coordinates, Allocator allocator = tmem)
{
	PlotPoint[] out = alloc::alloc_array(allocator, PlotPoint, (sz)coordinates.len);
	foreach (i, c : coordinates) out[i] = { c[0], c[1] };
	return { .points_ = out };
}

<*
 A line `y = f(x)` over `[min, max]` (either may be infinite) with `points` samples. The points are generated
 lazily for the visible x range. Rust: `PlotPoints::from_explicit_callback(f, min..=max, points)`.
*>
fn PlotPoints from_explicit_callback(ExplicitFn f, void* user, double min, double max, usz points)
	=> { .has_generator = true, .generator = { f, user, { min, max }, points } };

<*
 Draw a line based on a function `(x, y) = f(t)`: `points` values of t in `[t_min, t_max]` (or
 `[t_min, t_max)` if `include_end` is false), computed now into `allocator`. The range must be bounded.
 Rust: `PlotPoints::from_parametric_callback`.
*>
fn PlotPoints from_parametric_callback(ParametricFn f, void* user, double t_min, double t_max, usz points,
                                       bool include_end = true, Allocator allocator = tmem)
{
	PlotPoint[] out = alloc::alloc_array(allocator, PlotPoint, (sz)points);
	double increment = include_end ? (points > 1 ? (t_max - t_min) / (double)(points - 1) : 0.0)
	                               : (points > 0 ? (t_max - t_min) / (double)points : 0.0);
	for (usz i = 0; i < points; i++) out[i] = f(t_min + (double)i * increment, user);
	return { .points_ = out };
}

<* From a series of y-values; the x-values are their indices. Rust: `PlotPoints::from_ys_f32`. *>
fn PlotPoints from_ys_f32(float[] ys, Allocator allocator = tmem)
{
	PlotPoint[] out = alloc::alloc_array(allocator, PlotPoint, (sz)ys.len);
	foreach (i, y : ys) out[i] = { (double)i, (double)y };
	return { .points_ = out };
}

<* From a series of y-values; the x-values are their indices. Rust: `PlotPoints::from_ys_f64`. *>
fn PlotPoints from_ys_f64(double[] ys, Allocator allocator = tmem)
{
	PlotPoint[] out = alloc::alloc_array(allocator, PlotPoint, (sz)ys.len);
	foreach (i, y : ys) out[i] = { (double)i, y };
	return { .points_ = out };
}
