<* Alignment along one and two axes (Rust: `emath::Align`, `emath::Align2`) and the easing functions (`emath::easing`). *>
module emath;
import std::math @norecurse;

<* left/center/right or top/center/bottom alignment for e.g. anchors and layouts (Rust: `Align`). *>
enum Align : char (float factor)
{
	<* Left or top. *>
	MIN    { 0.0 }, // left or top
	<* Horizontal or vertical center. *>
	CENTER { 0.5 },
	<* Right or bottom. *>
	MAX    { 1.0 }, // right or bottom
}

<* Convenience for `MIN` (Rust: `Align::LEFT`). *>
const Align LEFT = MIN;
<* Convenience for `MAX` (Rust: `Align::RIGHT`). *>
const Align RIGHT = MAX;
<* Convenience for `MIN` (Rust: `Align::TOP`). *>
const Align TOP = MIN;
<* Convenience for `MAX` (Rust: `Align::BOTTOM`). *>
const Align BOTTOM = MAX;

<* Convert `MIN => 0.0`, `CENTER => 0.5` or `MAX => 1.0`. *>
fn float Align.to_factor(self) => self.factor;
<* Convert `MIN => -1.0`, `CENTER => 0.0` or `MAX => 1.0`. *>
fn float Align.to_sign(self) => self.factor * 2.0f - 1.0f;
<*
 Returns the inverse alignment.
 `MIN` becomes `MAX`, `CENTER` stays the same, `MAX` becomes `MIN` (Rust: `Align::flipped`).
*>
fn Align Align.flipped(self) => self == MIN ? MAX : (self == MAX ? MIN : CENTER);
<*
 Returns the inverse alignment.
 `MIN` becomes `MAX`, `CENTER` stays the same, `MAX` becomes `MIN`.
 Same as `flipped` (Rust's deprecated `Align::flip`).
*>
fn Align Align.flip(self) => self.flipped();

<*
 Returns a range of given size within a specified range.

 If the requested `size` is bigger than the size of `range`, then the returned
 range will not fit into the available `range`. The extra space will be allocated
 from:

 ```
 Align   Side
 MIN     right (end)
 CENTER  both
 MAX     left (start)
 ```

 Examples:
 ```
 // The size is smaller than a range
 MIN.align_size_within_range(2.0, { 10, 20 })    // { 10, 12 }
 CENTER.align_size_within_range(2.0, { 10, 20 }) // { 14, 16 }
 MAX.align_size_within_range(2.0, { 10, 20 })    // { 18, 20 }

 // The size is bigger than a range
 MIN.align_size_within_range(20.0, { 10, 20 })    // { 10, 30 }
 CENTER.align_size_within_range(20.0, { 10, 20 }) // { 5, 25 }
 MAX.align_size_within_range(20.0, { 10, 20 })    // { 0, 20 }

 // The size is infinity, but range is finite - a special case of the previous example
 MIN.align_size_within_range(float::inf, { 10, 20 })    // { 10, inf }
 CENTER.align_size_within_range(float::inf, { 10, 20 }) // { -inf, inf }
 MAX.align_size_within_range(float::inf, { 10, 20 })    // { -inf, 20 }
 ```

 The infinity-sized ranges can produce surprising results, if the size is also infinity,
 use such ranges carefully!

 ```
 // Allocating a size aligned for infinity bound will lead to empty ranges!
 MIN.align_size_within_range(2.0, { 10, float::inf })    // { 10, 12 }
 CENTER.align_size_within_range(2.0, { 10, float::inf }) // { inf, inf } (!)
 MAX.align_size_within_range(2.0, { 10, float::inf })    // { inf, inf } (!)

 MIN.align_size_within_range(2.0, { -float::inf, 20 })    // { -inf, -inf } (!)
 CENTER.align_size_within_range(2.0, { -float::inf, 20 }) // { -inf, -inf } (!)
 MAX.align_size_within_range(2.0, { -float::inf, 20 })    // { 18, 20 }

 // The infinity size will always return the given range if it has at least one infinity bound
 MIN.align_size_within_range(float::inf, { 10, float::inf })  // { 10, inf }, also CENTER and MAX
 MIN.align_size_within_range(float::inf, { -float::inf, 20 }) // { -inf, 20 }, also CENTER and MAX
 ```
*>
fn Rangef Align.align_size_within_range(self, float size, Rangef range)
{
	float min = range.min;
	float max = range.max;
	// An infinite size in an infinite range is the whole range (for CENTER too, which would otherwise give
	// `{ -inf, inf }`, e.g. for `Ui.horizontal_top` in a vertical scroll area).
	if (max - min == float::inf && size == float::inf) return range;
	switch (self)
	{
		case MIN: return { min, min + size };
		case CENTER:
			if (size == float::inf) return { float::inf * -1.0f, float::inf };
			float left = (min + max) * 0.5f - size * 0.5f;
			return { left, left + size };
		case MAX: return { max - size, max };
	}
}

<*
 Two-dimension alignment, e.g. `LEFT_TOP`: x and y (Rust: `Align2`). Rust's `x()` / `y()` getters are the
 fields `.x` / `.y` (C3 does not allow a method with the name of a field); `align2[0]` / `align2[1]` index like
 Rust's `Index`.
*>
struct Align2
{
	<* Alignment by the X (horizontal) axis. *>
	Align x;
	<* Alignment by the Y (vertical) axis. *>
	Align y;
}

<* Index 0 is x, 1 is y (Rust: `Index<usize> for Align2`). *>
fn Align Align2.get(self, sz index) @operator([]) => index == 0 ? self.x : self.y;
<* Set x (index 0) or y (index 1) (Rust: `IndexMut<usize> for Align2`). *>
fn void Align2.set(&self, sz index, Align value) @operator([]=)
{
	if (index == 0)
	{
		self.x = value;
	}
	else
	{
		self.y = value;
	}
}
<* Exact equality (Rust: `==`). *>
fn bool Align2.eq(self, Align2 other) @operator(==) => self.x == other.x && self.y == other.y;
<* A copy with the alignment on the horizontal axis set (Rust: `Align2::with_x`). *>
fn Align2 Align2.with_x(self, Align x) { self.x = x; return self; }
<* A copy with the alignment on the vertical axis set (Rust: `Align2::with_y`). *>
fn Align2 Align2.with_y(self, Align y) { self.y = y; return self; }
<* Set align on the horizontal axis (Rust: `Align2::set_x`). *>
fn void Align2.set_x(&self, Align x) { self.x = x; }
<* Set align on the vertical axis (Rust: `Align2::set_y`). *>
fn void Align2.set_y(&self, Align y) { self.y = y; }
<* Flip on the x-axis, e.g. `LEFT_TOP` -> `RIGHT_TOP` (Rust: `Align2::flipped_x`). *>
fn Align2 Align2.flipped_x(self) => self.with_x(self.x.flipped());
<* Flip on the x-axis. Same as `flipped_x` (Rust's deprecated `Align2::flip_x`). *>
fn Align2 Align2.flip_x(self) => self.flipped_x();
<* Flip on the y-axis, e.g. `LEFT_TOP` -> `LEFT_BOTTOM` (Rust: `Align2::flipped_y`). *>
fn Align2 Align2.flipped_y(self) => self.with_y(self.y.flipped());
<* Flip on the y-axis. Same as `flipped_y` (Rust's deprecated `Align2::flip_y`). *>
fn Align2 Align2.flip_y(self) => self.flipped_y();
<* Flip on both axes, e.g. `LEFT_TOP` -> `RIGHT_BOTTOM` (Rust: `Align2::flipped`). *>
fn Align2 Align2.flipped(self) => { self.x.flipped(), self.y.flipped() };

<*
 Used e.g. to anchor a piece of text to a part of the rectangle.
 Give a position within the rect, specified by the aligns.

 Moves `rect` so that this anchor is at its old `min` corner: e.g. `RIGHT_BOTTOM` puts the rectangle's
 bottom-right corner where its top-left was (Rust: `Align2::anchor_rect`).
*>
fn Rect Align2.anchor_rect(self, Rect rect)
{
	float x = self.x == MIN ? rect.left() : (self.x == CENTER ? rect.left() - 0.5f * rect.width() : rect.left() - rect.width());
	float y = self.y == MIN ? rect.top() : (self.y == CENTER ? rect.top() - 0.5f * rect.height() : rect.top() - rect.height());
	return rect::from_min_size({ x, y }, rect.size());
}

<*
 Allocates a rectangle of the specified `size` inside the `frame` rectangle
 around of its center.

 If `size` is bigger than the `frame`s size the returned rect will bounce out
 of the `frame` (Rust: `align::center_size_in_rect`).
*>
fn Rect center_size_in_rect(Vec2 size, Rect frame) => CENTER_CENTER.align_size_within_rect(size, frame);

<* Named anchors (Rust: `Align2::LEFT_BOTTOM` and friends). *>
const Align2 LEFT_BOTTOM = { MIN, MAX };
const Align2 LEFT_CENTER = { MIN, CENTER };
const Align2 LEFT_TOP = { MIN, MIN };
const Align2 CENTER_BOTTOM = { CENTER, MAX };
const Align2 CENTER_CENTER = { CENTER, CENTER };
const Align2 CENTER_TOP = { CENTER, MIN };
const Align2 RIGHT_BOTTOM = { MAX, MAX };
const Align2 RIGHT_CENTER = { MAX, CENTER };
const Align2 RIGHT_TOP = { MAX, MIN };

<* -1, 0, or +1 for each axis. *>
fn Vec2 Align2.to_sign(self) => { self.x.to_sign(), self.y.to_sign() };
<* The 0.0 / 0.5 / 1.0 factor on each axis. *>
fn Vec2 Align2.to_factor(self) => { self.x.factor, self.y.factor };
<* Flip on both axes. Same as `flipped` (Rust's deprecated `Align2::flip`). *>
fn Align2 Align2.flip(self) => self.flipped();

<* e.g. center a size within a given frame. *>
fn Rect Align2.align_size_within_rect(self, Vec2 size, Rect frame)
{
	Rangef xr = self.x.align_size_within_range(size.x, frame.x_range());
	Rangef yr = self.y.align_size_within_range(size.y, frame.y_range());
	return rect::from_x_y_ranges(xr, yr);
}

<*
 Returns the point on the rect's frame or in the center of a rect according
 to the alignments of this object.

 ```
 (*)-----------+------(*)------+-----------(*)--> X
  |            |               |            |
  |  Min, Min  |  Center, Min  |  Max, Min  |
  |            |               |            |
  +------------+---------------+------------+
  |            |               |            |
 (*)Min, Center|Center(*)Center|Max, Center(*)
  |            |               |            |
  +------------+---------------+------------+
  |            |               |            |
  |  Min, Max  | Center, Max   |  Max, Max  |
  |            |               |            |
 (*)-----------+------(*)------+-----------(*)
  |
  Y
 ```
*>
fn Pos2 Align2.pos_in_rect(self, Rect* rect) => rect.lerp_inside(self.to_factor());

<*
 Use this anchor to position something around `pos`,
 e.g. `RIGHT_TOP` means the right-top of the rect will end up at `pos`.
*>
fn Rect Align2.anchor_size(self, Pos2 pos, Vec2 size)
{
	float x = self.x == MIN ? pos.x : (self.x == CENTER ? pos.x - size.x * 0.5f : pos.x - size.x);
	float y = self.y == MIN ? pos.y : (self.y == CENTER ? pos.y - size.y * 0.5f : pos.y - size.y);
	return rect::from_min_size({ x, y }, size);
}

<* Associated items of `Align2`. *>
module emath::align2;
import emath;

<* `{ x, y }` (Rust: `Align2::new`). *>
fn Align2 new(Align x, Align y) => { x, y };

<*
 Easing functions for animations (Rust: `emath::easing`).

 Contains most easing functions from <https://easings.net/>.

 All functions take a value in `[0, 1]` and map 0 to 0 and 1 to 1.
 The output is also in `[0, 1]`, except for the `back_*` functions, which overshoot.

 "Ease in" means the motion starts slow and speeds up.
 "Ease out" means the motion starts fast and slows down.
 Use `Easing` to store the choice of curve as a value.

 Derived from <https://github.com/warrenm/AHEasing/blob/master/AHEasing/easing.c>.
*>
module emath::easing;
import emath, std::math @norecurse;

<*
 One of the easing curves in this module (Rust: `easing::Easing`). Default: `LINEAR`.

 Useful when you want to store the choice of easing, e.g. in a style.
*>
enum Easing : char
{
	<*
	 Constant speed: no easing in or out.

	 `y = x`
	*>
	LINEAR,
	<*
	 Ease in: starts slow, ends fast. Gentle acceleration.

	 Modeled after the parabola `y = x^2`.

	 <https://easings.net/#easeInQuad>
	*>
	QUADRATIC_IN,
	<*
	 Ease out: starts fast, ends slow. Gentle deceleration.

	 Same as `1.0 - quadratic_in(1.0 - t)`.

	 <https://easings.net/#easeOutQuad>
	*>
	QUADRATIC_OUT,
	<*
	 Ease in and out: slow at both ends, fast in the middle. Gentle.

	 <https://easings.net/#easeInOutQuad>
	*>
	QUADRATIC_IN_OUT,
	<*
	 Ease in: starts slow, ends fast. Stronger than `QUADRATIC_IN`.

	 Modeled after the curve `y = x^3`.

	 <https://easings.net/#easeInCubic>
	*>
	CUBIC_IN,
	<*
	 Ease out: starts fast, ends slow. Stronger than `QUADRATIC_OUT`.

	 Feels responsive, since most of the motion happens early.

	 <https://easings.net/#easeOutCubic>
	*>
	CUBIC_OUT,
	<*
	 Ease in and out: slow at both ends, fast in the middle. Stronger than `QUADRATIC_IN_OUT`.

	 <https://easings.net/#easeInOutCubic>
	*>
	CUBIC_IN_OUT,
	<*
	 Ease in: starts slow, ends fast. Very gentle, softer than `QUADRATIC_IN`.

	 Modeled after a quarter-cycle of a sine wave.

	 <https://easings.net/#easeInSine>
	*>
	SIN_IN,
	<*
	 Ease out: starts fast, ends slow. Very gentle, softer than `QUADRATIC_OUT`.

	 Modeled after a quarter-cycle of a sine wave.

	 <https://easings.net/#easeOutSine>
	*>
	SIN_OUT,
	<*
	 Ease in and out: slow at both ends, fast in the middle. Very gentle, softer than
	 `QUADRATIC_IN_OUT`.

	 Modeled after half a cycle of a cosine wave.

	 <https://easings.net/#easeInOutSine>
	*>
	SIN_IN_OUT,
	<*
	 Ease in: starts very slow, ends very fast, with a vertical slope at the end.

	 Modeled after shifted quadrant IV of the unit circle.

	 <https://easings.net/#easeInCirc>
	*>
	CIRCULAR_IN,
	<*
	 Ease out: starts very fast, with a vertical slope, and ends very slow.

	 Modeled after shifted quadrant II of the unit circle.

	 <https://easings.net/#easeOutCirc>
	*>
	CIRCULAR_OUT,
	<*
	 Ease in and out: very slow at both ends, with a steep jump in the middle.

	 <https://easings.net/#easeInOutCirc>
	*>
	CIRCULAR_IN_OUT,
	<*
	 Ease in: almost no motion at first, then very fast at the end. Strongest of the power
	 curves.

	 There is a small discontinuity at 0.

	 <https://easings.net/#easeInExpo>
	*>
	EXPONENTIAL_IN,
	<*
	 Ease out: very fast at first, then almost no motion at the end. Strongest of the power
	 curves.

	 There is a small discontinuity at 1.

	 <https://easings.net/#easeOutExpo>
	*>
	EXPONENTIAL_OUT,
	<*
	 Ease in and out: almost still at both ends, with a sharp jump in the middle.

	 There is a small discontinuity at 0 and 1.

	 <https://easings.net/#easeInOutExpo>
	*>
	EXPONENTIAL_IN_OUT,
	<*
	 Ease in with anticipation: first pulls back below 0, then accelerates to 1.

	 The output goes outside `[0, 1]`.

	 <https://easings.net/#easeInBack>
	*>
	BACK_IN,
	<*
	 Ease out with overshoot: goes past 1, then settles back to 1.

	 The output goes outside `[0, 1]`.

	 <https://easings.net/#easeOutBack>
	*>
	BACK_OUT,
	<*
	 Ease in and out with anticipation and overshoot: dips below 0 at the start and goes past 1 at
	 the end.

	 The output goes outside `[0, 1]`.

	 <https://easings.net/#easeInOutBack>
	*>
	BACK_IN_OUT,
	<*
	 Bounces in: several small bounces off 0 that grow, before reaching 1.

	 Each bounce is modeled as a parabola.

	 <https://easings.net/#easeInBounce>
	*>
	BOUNCE_IN,
	<*
	 Bounces out: reaches 1 quickly, then bounces off 1 with shrinking bounces, like a dropped ball.

	 Each bounce is modeled as a parabola.

	 <https://easings.net/#easeOutBounce>
	*>
	BOUNCE_OUT,
	<*
	 Bounces in and out: `BOUNCE_IN` for the first half, `BOUNCE_OUT` for the second.

	 Each bounce is modeled as a parabola.

	 <https://easings.net/#easeInOutBounce>
	*>
	BOUNCE_IN_OUT,
}

<* All easing curves, in the same order as the variants (Rust: `Easing::ALL`). *>
const Easing[22] ALL = {
	LINEAR, QUADRATIC_IN, QUADRATIC_OUT, QUADRATIC_IN_OUT, CUBIC_IN, CUBIC_OUT, CUBIC_IN_OUT,
	SIN_IN, SIN_OUT, SIN_IN_OUT, CIRCULAR_IN, CIRCULAR_OUT, CIRCULAR_IN_OUT,
	EXPONENTIAL_IN, EXPONENTIAL_OUT, EXPONENTIAL_IN_OUT, BACK_IN, BACK_OUT, BACK_IN_OUT,
	BOUNCE_IN, BOUNCE_OUT, BOUNCE_IN_OUT,
};

<* Map `t` in `[0, 1]` through this easing curve (Rust: `Easing::apply`). *>
fn float Easing.apply(self, float t)
{
	switch (self)
	{
		case LINEAR: return linear(t);
		case QUADRATIC_IN: return quadratic_in(t);
		case QUADRATIC_OUT: return quadratic_out(t);
		case QUADRATIC_IN_OUT: return quadratic_in_out(t);
		case CUBIC_IN: return cubic_in(t);
		case CUBIC_OUT: return cubic_out(t);
		case CUBIC_IN_OUT: return cubic_in_out(t);
		case SIN_IN: return sin_in(t);
		case SIN_OUT: return sin_out(t);
		case SIN_IN_OUT: return sin_in_out(t);
		case CIRCULAR_IN: return circular_in(t);
		case CIRCULAR_OUT: return circular_out(t);
		case CIRCULAR_IN_OUT: return circular_in_out(t);
		case EXPONENTIAL_IN: return exponential_in(t);
		case EXPONENTIAL_OUT: return exponential_out(t);
		case EXPONENTIAL_IN_OUT: return exponential_in_out(t);
		case BACK_IN: return back_in(t);
		case BACK_OUT: return back_out(t);
		case BACK_IN_OUT: return back_in_out(t);
		case BOUNCE_IN: return bounce_in(t);
		case BOUNCE_OUT: return bounce_out(t);
		case BOUNCE_IN_OUT: return bounce_in_out(t);
	}
}

const float PI @private = (float)math::PI;
const float FRAC_PI_2 @private = (float)math::HALF_PI;

<*
 Constant speed: no easing in or out.

 `y = x`
*>
fn float linear(float t) => t;
<*
 Ease in: starts slow, ends fast. Gentle acceleration.

 Modeled after the parabola `y = x^2`.

 <https://easings.net/#easeInQuad>
*>
fn float quadratic_in(float t) => t * t;
<*
 Ease out: starts fast, ends slow. Gentle deceleration.

 Same as `1.0 - quadratic_in(1.0 - t)`.

 <https://easings.net/#easeOutQuad>
*>
fn float quadratic_out(float t) => -(t * (t - 2.0f));
<*
 Ease in and out: slow at both ends, fast in the middle. Gentle.

 <https://easings.net/#easeInOutQuad>
*>
fn float quadratic_in_out(float t)
{
	if (t < 0.5f) return 2.0f * t * t;
	return (-2.0f * t * t) + (4.0f * t) - 1.0f;
}
<*
 Ease in: starts slow, ends fast. Stronger than `quadratic_in`.

 Modeled after the curve `y = x^3`.

 <https://easings.net/#easeInCubic>
*>
fn float cubic_in(float t) => t * t * t;
<*
 Ease out: starts fast, ends slow. Stronger than `quadratic_out`.

 Feels responsive, since most of the motion happens early.

 <https://easings.net/#easeOutCubic>
*>
fn float cubic_out(float t)
{
	float f = t - 1.0f;
	return f * f * f + 1.0f;
}
<*
 Ease in and out: slow at both ends, fast in the middle. Stronger than `quadratic_in_out`.

 <https://easings.net/#easeInOutCubic>
*>
fn float cubic_in_out(float t)
{
	if (t < 0.5f) return 4.0f * t * t * t;
	float f = 2.0f * t - 2.0f;
	return 0.5f * f * f * f + 1.0f;
}
<*
 Ease in: starts slow, ends fast. Very gentle, softer than `quadratic_in`.

 Modeled after a quarter-cycle of a sine wave.

 <https://easings.net/#easeInSine>
*>
fn float sin_in(float t) => math::sin((t - 1.0f) * FRAC_PI_2) + 1.0f;
<*
 Ease out: starts fast, ends slow. Very gentle, softer than `quadratic_out`.

 Modeled after a quarter-cycle of a sine wave.

 <https://easings.net/#easeOutSine>
*>
fn float sin_out(float t) => math::sin(t * FRAC_PI_2);
<*
 Ease in and out: slow at both ends, fast in the middle. Very gentle, softer than
 `quadratic_in_out`.

 Modeled after half a cycle of a cosine wave.

 <https://easings.net/#easeInOutSine>
*>
fn float sin_in_out(float t) => 0.5f * (1.0f - math::cos(t * PI));
<*
 Ease in: starts very slow, ends very fast, with a vertical slope at the end.

 Modeled after shifted quadrant IV of the unit circle.

 <https://easings.net/#easeInCirc>
*>
fn float circular_in(float t) => 1.0f - math::sqrt(1.0f - t * t);
<*
 Ease out: starts very fast, with a vertical slope, and ends very slow.

 Modeled after shifted quadrant II of the unit circle.

 <https://easings.net/#easeOutCirc>
*>
fn float circular_out(float t) => math::sqrt((2.0f - t) * t);
<*
 Ease in and out: very slow at both ends, with a steep jump in the middle.

 <https://easings.net/#easeInOutCirc>
*>
fn float circular_in_out(float t)
{
	if (t < 0.5f) return 0.5f * (1.0f - math::sqrt(1.0f - 4.0f * t * t));
	return emath::fast_midpoint(math::sqrt(-(2.0f * t - 3.0f) * (2.0f * t - 1.0f)), 1.0f);
}
<*
 Ease in: almost no motion at first, then very fast at the end.

 There is a small discontinuity at 0.

 <https://easings.net/#easeInExpo>
*>
fn float exponential_in(float t)
{
	if (t == 0.0f) return t;
	return math::pow(2.0f, 10.0f * (t - 1.0f));
}
<*
 Ease out: very fast at first, then almost no motion at the end.

 There is a small discontinuity at 1.

 <https://easings.net/#easeOutExpo>
*>
fn float exponential_out(float t)
{
	if (t == 1.0f) return t;
	return 1.0f - math::pow(2.0f, -10.0f * t);
}
<*
 Ease in and out: almost still at both ends, with a sharp jump in the middle.

 There is a small discontinuity at 0 and 1.

 <https://easings.net/#easeInOutExpo>
*>
fn float exponential_in_out(float t)
{
	if (t == 0.0f || t == 1.0f) return t;
	if (t < 0.5f) return 0.5f * math::pow(2.0f, 20.0f * t - 10.0f);
	return 1.0f - 0.5f * math::pow(2.0f, -20.0f * t + 10.0f);
}
<*
 Ease in with anticipation: first pulls back below 0, then accelerates to 1.

 The output goes outside `[0, 1]`.

 <https://easings.net/#easeInBack>
*>
fn float back_in(float t) => t * t * t - t * math::sin(t * PI);
<*
 Ease out with overshoot: goes past 1, then settles back to 1.

 The output goes outside `[0, 1]`.

 <https://easings.net/#easeOutBack>
*>
fn float back_out(float t)
{
	float f = 1.0f - t;
	return 1.0f - (f * f * f - f * math::sin(f * PI));
}
<*
 Ease in and out with anticipation and overshoot: dips below 0 at the start and goes past 1 at
 the end.

 The output goes outside `[0, 1]`.

 <https://easings.net/#easeInOutBack>
*>
fn float back_in_out(float t)
{
	if (t < 0.5f)
	{
		float f = 2.0f * t;
		return 0.5f * (f * f * f - f * math::sin(f * PI));
	}
	float f = 1.0f - (2.0f * t - 1.0f);
	return 0.5f * (1.0f - (f * f * f - f * math::sin(f * PI))) + 0.5f;
}
<*
 Bounces in: several small bounces off 0 that grow, before reaching 1.

 Each bounce is modeled as a parabola.

 <https://easings.net/#easeInBounce>
*>
fn float bounce_in(float t) => 1.0f - bounce_out(1.0f - t);
<*
 Bounces out: reaches 1 quickly, then bounces off 1 with shrinking bounces, like a dropped ball.

 Each bounce is modeled as a parabola.

 <https://easings.net/#easeOutBounce>
*>
fn float bounce_out(float t)
{
	if (t < 4.0f / 11.0f) return (121.0f / 16.0f) * t * t;
	if (t < 8.0f / 11.0f) return (363.0f / 40.0f) * t * t + (-99.0f / 10.0f) * t + 17.0f / 5.0f;
	if (t < 9.0f / 10.0f) return (4356.0f / 361.0f) * t * t + (-35442.0f / 1805.0f) * t + 16061.0f / 1805.0f;
	return (54.0f / 5.0f) * t * t + (-513.0f / 25.0f) * t + 268.0f / 25.0f;
}
<*
 Bounces in and out: `bounce_in` for the first half, `bounce_out` for the second.

 Each bounce is modeled as a parabola.

 <https://easings.net/#easeInOutBounce>
*>
fn float bounce_in_out(float t)
{
	if (t < 0.5f) return 0.5f * bounce_in(t * 2.0f);
	return 0.5f * bounce_out(t * 2.0f - 1.0f) + 0.5f;
}
