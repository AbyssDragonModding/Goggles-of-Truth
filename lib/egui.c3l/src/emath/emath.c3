<*
 emath: the math crate of egui, ported to C3.

 Opinionated 2D math library for building GUIs.
 Includes vectors, positions, rectangles etc.

 Conventions (unless otherwise specified):

 * All angles are in radians
 * X+ is right and Y+ is down.
 * (0,0) is left top.
 * Dimension order is always `x y`

 emath does not strive to become a general purpose or all-powerful math library.

 Vec2 and Pos2 are aliases of the native `float[<2>]` vector, so every vector
 operator (+ - * /, unary -, ==, swizzles such as `.yx`, indexing `v[0]`) and the std::math vector methods
 work on them directly. These ARE the Rust methods of the same name:
 `length`, `length_sq`, `dot`, `distance`, `distance_sq`, `floor`, `round`, `ceil`, `clamp(min, max)`,
 `lerp(other, t)` (Rust: `Pos2::lerp`), `.x`/`.y`, `.yx`.

 Mapped differently because the builtin name has another meaning:
 - Rust `Vec2::min(other)` / `max(other)` (component-wise): `math::min(a, b)` / `math::max(a, b)`, or
   `a.at_most(b)` / `a.at_least(b)`. The builtin `v.min()` / `v.max()` is the reduction (Rust `min_elem` / `max_elem`).
 - Rust `Vec2::angle()`: `v.angle_rad()` (the builtin `v.angle(other)` is the angle between two vectors).
 - Rust trait `NumExt` (`at_least` / `at_most`): the generic macros `emath::at_least(x, lo)` / `emath::at_most(x, hi)`
   for every scalar, and the `Vec2.at_least` / `Vec2.at_most` methods.
 - Rust traits `One` and `Real` are generic bounds for `lerp` / `remap`; C3 macros are duck-typed, so they are the
   compile-time macros `one::implemented($Type)` / `one::of($Type)` (Rust `T::ONE`) and `real::implemented($Type)` /
   `real::@is_real(x)`, for `@require` contracts (see numeric.c3). `Numeric` is the generic macro set in `emath::numeric`, `Float::ord` is `float.ord()` /
   `double.ord()` (see `emath::ordered_float`), and `GuiRounding` is the `round_ui` / `floor_ui` / `round_to_pixels` /
   `round_to_pixel_center` methods on float, double, Vec2/Pos2 and Rect.
 - Rust `Option` returns become Optionals with an emath fault (`NOTHING_TO_LERP`, `NOT_ENOUGH_DATA`, `NO_CANDIDATES`).
*>
module emath;
import std::math @norecurse, std::core::string;

<*
 A vector has a direction and length (Rust: `emath::Vec2`). A `Vec2` is often used to represent a size.

 emath represents positions using `Pos2` (in C3 the same type). Normally the units are points (logical pixels).
 `x` is rightwards (width), `y` is downwards (height).
*>
alias Vec2 = float[<2>];
<*
 A position on screen (Rust: `emath::Pos2`). Same C3 type as `Vec2`.

 Normally given in points (logical pixels). `x` is how far to the right, `y` how far down.

 Mathematically this is known as a "point", but the term position was chosen so not to
 conflict with the unit (one point = X physical pixels).
*>
alias Pos2 = float[<2>];

<* Constant vectors (Rust: `Vec2::ZERO`, `Vec2::X`, ...; also in `emath::vec2`). *>
const Vec2 VEC2_ZERO = { 0, 0 };
<* Right (Rust: `Vec2::X`). *>
const Vec2 VEC2_X = { 1, 0 };
<* Down (Rust: `Vec2::Y`). *>
const Vec2 VEC2_Y = { 0, 1 };
<* +X (Rust: `Vec2::RIGHT`). *>
const Vec2 VEC2_RIGHT = { 1, 0 };
<* -X (Rust: `Vec2::LEFT`). *>
const Vec2 VEC2_LEFT = { -1, 0 };
<* -Y (Rust: `Vec2::UP`). *>
const Vec2 VEC2_UP = { 0, -1 };
<* +Y (Rust: `Vec2::DOWN`). *>
const Vec2 VEC2_DOWN = { 0, 1 };
const Vec2 VEC2_INFINITY = { float::inf, float::inf };
<*
 The zero position, the origin (Rust: `Pos2::ZERO`).
 The top left corner in a GUI.
*>
const Pos2 POS2_ZERO = { 0, 0 };

<* `vec2(x, y) == vec2::new(x, y)` *>
macro Vec2 vec2(x, y) @builtin => { (float)x, (float)y };
<* `pos2(x, y) == pos2::new(x, y)` *>
macro Pos2 pos2(x, y) @builtin => { (float)x, (float)y };
<* Set both `x` and `y` to the same value. *>
macro Vec2 splat(v) => { (float)v, (float)v };

// ---- Vec2 / Pos2 helpers (methods on float[<2>])

<*
 More readable version of the component-wise minimum `self.min(other)` (Rust: `NumExt::at_most`;
 `Vec2::min` clashes with the builtin reduction).
*>
fn Vec2 Vec2.at_most(self, Vec2 other) => math::min(self, other);
<*
 More readable version of the component-wise maximum `self.max(other)` (Rust: `NumExt::at_least`;
 `Vec2::max` clashes with the builtin reduction).
*>
fn Vec2 Vec2.at_least(self, Vec2 other) => math::max(self, other);
<* Returns the minimum of `self.x` and `self.y` (Rust: `Vec2::min_elem`). *>
fn float Vec2.min_elem(self) => math::min(self.x, self.y);
<* Returns the maximum of `self.x` and `self.y` (Rust: `Vec2::max_elem`). *>
fn float Vec2.max_elem(self) => math::max(self.x, self.y);
<* Rotates the vector by 90°, i.e. positive X to positive Y (clockwise in egui coordinates, where y points down). *>
fn Vec2 Vec2.rot90(self) => { self.y, -self.x };
<*
 Measures the angle of the vector, in radians (Rust: `Vec2::angle`; the builtin `angle(other)` takes the name).

 The angle is 0 for `vec2::ZERO`, `vec2::X` and `vec2::RIGHT`, `0.25 * TAU` for `vec2::DOWN` / `vec2::Y`
 and `-0.25 * TAU` for `vec2::UP`.
*>
fn float Vec2.angle_rad(self) => math::atan2(self.y, self.x);
<*
 Create a unit vector with the given CW angle (in radians).
 * An angle of zero gives the unit X axis.
 * An angle of TAU/4 = 90° gives the unit Y axis.
*>
fn Vec2 angled(float angle) => { math::cos(angle), math::sin(angle) };
<* Safe normalize: returns zero if input is zero. *>
fn Vec2 Vec2.normalized(self)
{
	float len = self.length();
	if (len <= 0) return VEC2_ZERO;
	return self / len;
}
<* True if all members are also finite. *>
fn bool Vec2.is_finite(self) => !math::is_inf(self.x) && !math::is_nan(self.x) && !math::is_inf(self.y) && !math::is_nan(self.y);
<* True if any member is NaN. *>
fn bool Vec2.any_nan(self) => math::is_nan(self.x) || math::is_nan(self.y);
<* Component-wise absolute value. *>
fn Vec2 Vec2.abs(self) => math::abs(self);
<* Approximate equality within `eps`. *>
fn bool Vec2.approx_eq(self, Vec2 other, float eps = 1e-5) => math::abs(self.x - other.x) <= eps && math::abs(self.y - other.y) <= eps;
<* Exact component-wise equality. *>
fn bool Vec2.eq(self, Vec2 other) => self == other;
<*
 Treat this vector as a position (Rust: `Vec2::to_pos2`; `Vec2` and `Pos2` are the same C3 type).
 `v.to_pos2()` is equivalent to `pos2::ZERO + v`.
*>
fn Pos2 Vec2.to_pos2(self) => self;
<*
 The vector from origin to this position (Rust: `Pos2::to_vec2`; `Vec2` and `Pos2` are the same C3 type).
 `p.to_vec2()` is equivalent to `p - pos2::ZERO`.
*>
fn Vec2 Pos2.to_vec2(self) => self;
<* Checks if `self` has length `1.0` up to a precision of about `1e-6` (Rust: `Vec2::is_normalized`). *>
fn bool Vec2.is_normalized(self) => math::abs(self.length_sq() - 1.0f) < 2e-6f;

// ---- scalar helpers

<*
 Linear interpolation: `a + (b - a) * t`, i.e. `a` at `t = 0` and `b` at `t = 1` (Rust: `lerp(a..=b, t)`).
 `t` outside [0, 1] extrapolates.

 ```
 lerp(1.0, 5.0, 0.0) // 1.0
 lerp(1.0, 5.0, 0.5) // 3.0
 lerp(1.0, 5.0, 2.0) // 9.0
 ```
*>
macro lerp(a, b, t) => a + (b - a) * t;

<*
 This is a faster version of a midpoint which doesn't handle overflow: `(a + b) / 2`
 (Rust: `fast_midpoint`). Works on any numeric or vector type.
*>
macro fast_midpoint(a, b) => (a + b) / 2;

<* Wrap angle (radians) to the `[-PI, PI]` range (Rust: `normalized_angle`). *>
fn float normalized_angle(float angle)
{
	angle = angle % (float)math::TAU;
	if (angle > (float)math::PI)
	{
		angle -= (float)math::TAU;
	}
	else if (angle < -(float)math::PI)
	{
		angle += (float)math::TAU;
	}
	return angle;
}

<* An easing curve as a lambda: maps `t` in [0, 1] to [0, 1]. `user` is passed through (Rust: `impl Fn(f32) -> f32`). *>
alias EasingFn = fn float(float t, void* user);

<*
 If you have a value animating over time,
 how much towards its target do you need to move it this frame?

 You only need to store the start time and target value in order to animate using this function:
 ```
 float t = emath::interpolation_factor(anim.start_time, anim.end_time, now, dt, &my_ease_in_ease_out);
 anim.current_value = emath::lerp(anim.current_value, anim.target_value, t);
 ```
 (Rust: `interpolation_factor((start_time, end_time), current_time, dt, easing)`).
*>
fn float interpolation_factor(double start_time, double end_time, double current_time, float dt, EasingFn easing, void* user = null)
{
	float animation_duration = (float)(end_time - start_time);
	double prev_time = current_time - (double)dt;
	float prev_t = easing((float)(prev_time - start_time) / animation_duration, user);
	float end_t = easing((float)(current_time - start_time) / animation_duration, user);
	if (end_t < 1.0f) return (end_t - prev_t) / (1.0f - prev_t);
	return 1.0f;
}

<*
 Ease in, ease out (Rust: `ease_in_ease_out`).

 `f(0) = 0, f'(0) = 0, f(1) = 1, f'(1) = 0`.
*>
fn float ease_in_ease_out(float t)
{
	t = math::clamp(t, 0.0f, 1.0f);
	return math::clamp(3.0f * t * t - 2.0f * t * t * t, 0.0f, 1.0f);
}

<*
 Where in the range `[min, max]` is this value? Returns 0-1 if within the range.

 Returns <0 if before and >1 if after.

 Returns the `NOTHING_TO_LERP` fault if the input range is zero-width (Rust returns `None`).

 ```
 inverse_lerp(1.0, 5.0, 1.0) // 0.0
 inverse_lerp(1.0, 5.0, 3.0) // 0.5
 inverse_lerp(1.0, 5.0, 9.0) // 2.0
 inverse_lerp(1.0, 1.0, 3.0) // NOTHING_TO_LERP
 ```
*>
fn float? inverse_lerp(float min, float max, float value)
{
	if (min == max) return NOTHING_TO_LERP~;
	return (value - min) / (max - min);
}

<* Returned by `inverse_lerp` for an empty range (Rust returns `None`). *>
excuse NOTHING_TO_LERP;
<* Returned by the `History` statistics when there are too few samples (Rust returns `None`). *>
excuse NOT_ENOUGH_DATA;
<* Returned by `rect_align::find_best_align` when given no candidates (Rust returns `None`). *>
excuse NO_CANDIDATES;

<*
 Linearly remap a value from one range to another,
 so that when `x == from.min` returns `to.min`
 and when `x == from.max` returns `to.max`.

 `from.min` and `from.max` should not be equal.
*>
fn float remap(float x, Rangef from, Rangef to)
{
	float t = (x - from.min) / (from.max - from.min);
	return lerp(to.min, to.max, t);
}

<* Like `remap`, but also clamps the value so that the returned value is always in the `to` range. *>
fn float remap_clamp(float x, Rangef from, Rangef to)
{
	if (from.max < from.min) return remap_clamp(x, from.flip(), to.flip());
	if (x <= from.min) return to.min;
	if (x >= from.max) return to.max;
	float t = (x - from.min) / (from.max - from.min);
	if (1.0 <= t) return to.max;
	return lerp(to.min, to.max, t);
}

<* Same as `remap_clamp` for doubles. *>
fn double remap_clamp_f64(double x, double from_min, double from_max, double to_min, double to_max)
{
	if (from_max < from_min) return remap_clamp_f64(x, from_max, from_min, to_max, to_min);
	if (x <= from_min) return to_min;
	if (x >= from_max) return to_max;
	double t = (x - from_min) / (from_max - from_min);
	return to_min + (to_max - to_min) * t;
}

<* Same as `remap` for doubles. *>
fn double remap_f64(double x, double from_min, double from_max, double to_min, double to_max)
{
	double t = (x - from_min) / (from_max - from_min);
	return to_min + (to_max - to_min) * t;
}

<* Clamp a scalar. *>
macro clamp(x, lo, hi) => x < lo ? lo : (x > hi ? hi : x);

<* More readable version of `max(x, min)` (Rust: `NumExt::at_least`). *>
macro at_least(x, min) => x < min ? min : x;
<* More readable version of `min(x, max)` (Rust: `NumExt::at_most`). *>
macro at_most(x, max) => x > max ? max : x;

<*
 Round a value to the given number of decimal places.

 Requesting 1074 or more decimal places returns `value` unchanged, since that is
 enough decimal places to represent every finite `f64` exactly.

 @require decimals >= 0 : "Number of decimals cannot be negative"
*>
fn double round_to_decimals(double value, int decimals)
{
	// The smallest positive f64 is 2^-1074, so more precision cannot change it or any other f64.
	if (decimals >= 1074) return value;

	// This is a stupid way of doing this, but stupid works.
	@pool()
	{
		return string::tformat("%.*f", decimals, value).to_double() ?? value;
	};
}

<*
 Use as few decimals as possible to show the value accurately, but within the given range
 `[min_decimals, max_decimals]` (Rust: `format_with_decimals_in_range(value, min..=max)`).

 Decimals are counted after the decimal point. "Accurately" means as an f32.
 The string is allocated with `allocator`.
*>
fn String format_with_decimals_in_range(Allocator allocator, double value, sz min_decimals, sz max_decimals)
{
	sz max_d = max_decimals > 16 ? 16 : max_decimals;
	sz min_d = min_decimals > max_d ? max_d : min_decimals;
	for (sz d = min_d; d < max_d; d++)
	{
		String text = string::tformat("%.*f", (int)d, value);
		double? parsed = text.to_double();
		if (try parsed)
		{
			if (almost_equal((float)parsed, (float)value, 16.0 * math::FLOAT_EPSILON)) return text.copy(allocator);
		}
	}
	return string::format(allocator, "%.*f", (int)max_d, value);
}

<* Format with at least `decimals` decimals and at most 6 (Rust: `format_with_minimum_decimals`). *>
fn String format_with_minimum_decimals(Allocator allocator, double value, sz decimals)
	=> format_with_decimals_in_range(allocator, value, decimals, 6);

<*
 Return true when arguments are the same within some rounding error.

 For instance `almost_equal(x, x_to_degrees_and_back, FLOAT_EPSILON)` should hold true for all x.
 The `epsilon` can be the f32 epsilon to handle simple transforms (like degrees -> radians)
 but should be higher to handle more complex transformations.
*>
fn bool almost_equal(double a, double b, double epsilon)
{
	if (a == b) return true;
	double abs_max = math::max(math::abs(a), math::abs(b));
	return abs_max <= epsilon || math::abs(a - b) / abs_max <= epsilon;
}

<*
 Calculate a lerp-factor for exponential smoothing using a time step.

 * `exponential_smooth_factor(0.90, 1.0, dt)`: reach 90% in 1.0 seconds
 * `exponential_smooth_factor(0.50, 0.2, dt)`: reach 50% in 0.2 seconds

 Example:
 ```
 float t = exponential_smooth_factor(0.90, 0.2, dt); // reach 90% in 0.2 seconds
 smoothed_value = lerp(smoothed_value, target_value, t);
 ```
*>
fn float exponential_smooth_factor(float reach_this_fraction, float in_this_many_seconds, float dt)
{
	return 1.0f - math::pow(1.0f - reach_this_fraction, dt / in_this_many_seconds);
}

<*
 Find the "simplest" number in a closed range [min, max], i.e. the one with the fewest decimal digits.

 So in the range `[0.83, 1.354]` you will get `1.0`, and for `[0.37, 0.48]` you will get `0.4`.
 This is used when dragging sliders etc to get the values that users are most likely to desire.
 This assumes a decimal centric user (Rust: `smart_aim::best_in_range_f64`).
*>
fn double best_in_range_f64(double min, double max)
{
	// Avoid NaN if we can:
	if (math::is_nan(min)) return max;
	if (math::is_nan(max)) return min;

	if (max < min) return best_in_range_f64(max, min);
	if (min == max) return min;
	if (min <= 0.0 && 0.0 <= max) return 0.0; // always prefer zero
	if (min < 0.0) return -best_in_range_f64(-max, -min);

	// Now 0 < min < max. Prefer finite numbers:
	if (math::is_inf(max)) return min;

	double min_exponent = math::log10(min);
	double max_exponent = math::log10(max);

	if (math::floor(min_exponent) != math::floor(max_exponent))
	{
		// Different orders of magnitude.
		// Pick the geometric center of the two:
		double exponent = fast_midpoint(min_exponent, max_exponent);
		return math::pow(10.0, math::round(exponent));
	}

	if (math::round(min_exponent) == min_exponent) return math::pow(10.0, min_exponent);
	if (math::round(max_exponent) == max_exponent) return math::pow(10.0, max_exponent);

	// Find the proper scale, and then convert to integers:
	int scale = SMART_AIM_NUM_DECIMALS - (int)math::floor(max_exponent) - 1;
	double scale_factor = math::pow(10.0, (double)scale);

	char[SMART_AIM_NUM_DECIMALS] min_str = to_decimal_string((ulong)math::round(min * scale_factor));
	char[SMART_AIM_NUM_DECIMALS] max_str = to_decimal_string((ulong)math::round(max * scale_factor));

	// We now have two positive integers of the same length.
	// We want to find the first non-matching digit,
	// which we will call the "deciding digit".
	// Everything before it will be the same,
	// everything after will be zero,
	// and the deciding digit itself will be picked as a "smart average"
	// min:    12345
	// max:    12780
	// output: 12500
	char[SMART_AIM_NUM_DECIMALS] ret_str;

	for (int i = 0; i < SMART_AIM_NUM_DECIMALS; i++)
	{
		if (min_str[i] == max_str[i])
		{
			ret_str[i] = min_str[i];
			continue;
		}
		// Found the deciding digit at index `i`
		int deciding_digit_min = min_str[i];
		int deciding_digit_max = max_str[i];

		for (int j = i + 1; j < SMART_AIM_NUM_DECIMALS; j++)
		{
			if (min_str[j] != 0)
			{
				// There are more digits coming after `deciding_digit_min`, so we cannot pick it.
				// So the true min of what we can pick is one greater:
				deciding_digit_min += 1;
				break;
			}
		}

		int deciding_digit;
		if (deciding_digit_min == 0)
		{
			deciding_digit = 0;
		}
		else if (deciding_digit_min <= 5 && 5 <= deciding_digit_max)
		{
			deciding_digit = 5; // 5 is the roundest number in the range
		}
		else
		{
			deciding_digit = (deciding_digit_min + deciding_digit_max) / 2;
		}

		ret_str[i] = (char)deciding_digit;

		ulong value = 0;
		foreach (c : ret_str) value = value * 10 + c;
		return (double)value / scale_factor;
	}

	return min; // All digits are the same. Already handled earlier, but better safe than sorry
}

const int SMART_AIM_NUM_DECIMALS @private = 16;

<* The decimal digits of `v`, zero padded to 16. *>
fn char[SMART_AIM_NUM_DECIMALS] to_decimal_string(ulong v) @private
{
	char[SMART_AIM_NUM_DECIMALS] ret;
	for (int i = SMART_AIM_NUM_DECIMALS - 1; i >= 0; i--)
	{
		ret[i] = (char)(v % 10);
		v /= 10;
	}
	return ret;
}

<* Associated items of `Vec2`: `vec2::ZERO`, `vec2::splat(..)`, ... mirror Rust's `Vec2::ZERO`. *>
module emath::vec2;
import emath;

<* Constant vectors (Rust: `Vec2::ZERO`, `Vec2::X`, ...). *>
const Vec2 ZERO = emath::VEC2_ZERO;
<* Right (Rust: `Vec2::X`). *>
const Vec2 X = emath::VEC2_X;
<* Down (Rust: `Vec2::Y`). *>
const Vec2 Y = emath::VEC2_Y;
<* +X (Rust: `Vec2::RIGHT`). *>
const Vec2 RIGHT = emath::VEC2_RIGHT;
<* -X (Rust: `Vec2::LEFT`). *>
const Vec2 LEFT = emath::VEC2_LEFT;
<* -Y (Rust: `Vec2::UP`). *>
const Vec2 UP = emath::VEC2_UP;
<* +Y (Rust: `Vec2::DOWN`). *>
const Vec2 DOWN = emath::VEC2_DOWN;
const Vec2 INFINITY = emath::VEC2_INFINITY;
<* Both components 1 (Rust: `Vec2::ONE`). *>
const Vec2 ONE = { 1, 1 };
<* Both components NaN (Rust: `Vec2::NAN`). *>
const Vec2 NAN = { float::nan, float::nan };
<* `{ x, y }` (Rust: `Vec2::new`). *>
fn Vec2 new(float x, float y) => { x, y };
<*
 Create a unit vector with the given CW angle in radians (Rust: `Vec2::angled`).
 Zero gives the unit X axis; TAU/4 = 90° gives the unit Y axis.
*>
alias angled = emath::angled;
<* Set both `x` and `y` to the same value `v` (Rust: `Vec2::splat`). *>
macro Vec2 splat(v) => { (float)v, (float)v };

<* Associated items of `Pos2`. *>
module emath::pos2;
import emath;

<*
 The zero position, the origin (Rust: `Pos2::ZERO`).
 The top left corner in a GUI.
*>
const Pos2 ZERO = emath::POS2_ZERO;
<* Both coordinates NaN (Rust: `Pos2::NAN`). *>
const Pos2 NAN = { float::nan, float::nan };
<* `{ x, y }` (Rust: `Pos2::new`). *>
fn Pos2 new(float x, float y) => { x, y };
