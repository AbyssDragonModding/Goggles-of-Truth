<*
 Grid spacing (egui_plot/src/grid.rs): where the grid lines and axis ticks go.

   plot.x_grid_spacer(egui_plot::log_grid_spacer(5))
   plot.y_grid_spacer(egui_plot::uniform_grid_spacer(fn double[3](GridInput in, void* u) => { 1, 5, 25 }, null))
   plot.x_grid_spacer({ .func = &my_marks, .user = data })   // fully custom: return all marks
*>
module egui_plot;
import egui, emath, std::math @norecurse, std::collections::list;

<* Input for "grid spacer" functions. See `Plot.x_grid_spacer` and `Plot.y_grid_spacer`. Rust: `GridInput`. *>
struct GridInput
{
	<* Min/max of the visible data range (the values at the two edges of the plot, for the current axis). *>
	double[2] bounds;
	<*
	 Recommended (but not required) lower bound on the step size returned by custom grid spacers.

	 Computed as the ratio between the diagram's bounds (in plot coordinates) and the viewport (in frame/window
	 coordinates), scaled up to represent the minimal possible step.

	 Always positive.
	*>
	double base_step_size;
}

<* One mark (horizontal or vertical line, and tick) in the background grid of a plot. Rust: `GridMark`. *>
struct GridMark
{
	<* X or Y value in the plot. *>
	double value;
	<*
	 The (approximate) distance to the next value of the same thickness.

	 Determines how thick the grid line is painted. It's not important that `step_size` matches the difference
	 between two `value`s precisely, but rather that grid marks of the same thickness have the same `step_size`.
	 For example, months can have a different number of days, but consistently using a `step_size` of 30 days is
	 a valid approximation.
	*>
	double step_size;
}

<* A custom grid spacer: all marks of the visible range, allocated in `tmem`. Rust: `Fn(GridInput) -> Vec<GridMark>`. *>
alias GridSpacerFn = fn GridMark[](GridInput input, void* user);
<* Three step sizes for `uniform_grid_spacer`. Rust: `Fn(GridInput) -> [f64; 3]`. *>
alias UniformGridSpacerFn = fn double[3](GridInput input, void* user);

<*
 A grid spacer: `func` + `user`, or one made by `log_grid_spacer` / `uniform_grid_spacer`.
 Rust: `GridSpacer` (`Box<dyn Fn(GridInput) -> Vec<GridMark>>`).
*>
struct GridSpacer
{
	GridSpacerFn func;  // custom spacer (used if set)
	void* user;  // passed to `func` / `uniform`
	UniformGridSpacerFn uniform;  // set by `uniform_grid_spacer`
	long log_base;  // set by `log_grid_spacer`
}

<* The marks of the visible range, allocated in `tmem`. *>
fn GridMark[] GridSpacer.call(&self, GridInput input)
{
	if (self.func) return self.func(input, self.user);
	if (self.uniform) return generate_marks(self.uniform(input, self.user), input.bounds);
	double log_base = (double)(self.log_base ? self.log_base : 10);
	// Degenerate cases
	if (math::abs(input.base_step_size) < math::DOUBLE_EPSILON) return {};
	// The distance between two of the thinnest grid lines is "rounded" up to the next-bigger power of base.
	double smallest_visible_unit = next_power(input.base_step_size, log_base);
	return generate_marks({ smallest_visible_unit, smallest_visible_unit * log_base, smallest_visible_unit * log_base * log_base },
		input.bounds);
}

<*
 Recursively splits the grid into `log_base` subdivisions (e.g. 100, 10, 1). Rust: `log_grid_spacer`.

 @param log_base : "The logarithmic base: how many times each grid unit is subdivided. 10 is typical."
*>
fn GridSpacer log_grid_spacer(long log_base) => { .log_base = log_base };

<*
 Splits the grid into uniform-sized spacings (e.g. 100, 25, 1). Rust: `uniform_grid_spacer`.

 `spacer` should return 3 positive step sizes, designating where the lines in the grid are drawn. Lines are
 thicker for larger step sizes. The order of the returned values is irrelevant.

 Why only 3 step sizes? Three is the number of different line thicknesses that egui typically uses in the grid.
 Ideally, those 3 are not hardcoded values, but depend on the visible range (accessible through `GridInput`).
*>
fn GridSpacer uniform_grid_spacer(UniformGridSpacerFn spacer, void* user = null) => { .uniform = spacer, .user = user };

<* The next bigger power of `base`: next_power(0.02, 10) == 0.1. Rust: `next_power`. *>
fn double next_power(double value, double base) @private
	=> math::pow(base, math::ceil(math::ln(math::abs(value)) / math::ln(base)));

<* All multiples of the three step sizes within `bounds`, sorted, without near-duplicates. Rust: `generate_marks`. *>
fn GridMark[] generate_marks(double[3] step_sizes, double[2] bounds) @private
{
	List{GridMark} steps;
	steps.init(tmem);
	for (int i = 0; i < 3; i++) fill_marks_between(&steps, step_sizes[i], bounds);
	// Stable sort by value (insertion sort: the three runs are already sorted).
	GridMark[] s = steps.array_view();
	for (usz i = 1; i < s.len; i++)
	{
		GridMark m = s[i];
		usz j = i;
		while (j > 0 && s[j - 1].value > m.value)
		{
			s[j] = s[j - 1];
			j--;
		}
		s[j] = m;
	}
	double min_step = math::min(step_sizes[0], math::min(step_sizes[1], step_sizes[2]));
	double eps = 0.1 * min_step;   // avoid putting two ticks too closely together
	usz n = 0;
	foreach (m : s)
	{
		if (n > 0 && math::abs(s[n - 1].value - m.value) < eps)
		{
			if (s[n - 1].step_size < m.step_size) s[n - 1] = m;   // keep the one with the largest step size
			continue;
		}
		s[n++] = m;
	}
	return s[:n];
}

<* Append all multiples of `step_size` in `[min, max)`. Rust: `fill_marks_between`. *>
fn void fill_marks_between(List{GridMark}* out, double step_size, double[2] bounds) @private
{
	if (!(step_size > 0) || math::is_inf(step_size)) return;
	long first = (long)math::ceil(bounds[0] / step_size);
	long last = (long)math::ceil(bounds[1] / step_size);
	if (last - first > 100_000) return;   // absurd zoom: don't hang
	for (long i = first; i < last; i++) out.push({ (double)i * step_size, step_size });
}
