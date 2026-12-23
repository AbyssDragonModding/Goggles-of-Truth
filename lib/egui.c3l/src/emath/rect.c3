<* Ranges, rectangles and transforms (Rust: `emath::{Rangef, Rect, RectTransform, TSTransform}`). *>
module emath;
import std::math @norecurse, std::io, std::collections::list, std::sort;

<* Inclusive range of floats, i.e. `min..=max` (Rust: `Rangef`). *>
struct Rangef
{
	float min;
	float max;
}

<* Infinite range that contains everything, from -∞ to +∞, inclusive (Rust: `Rangef::EVERYTHING`). *>
const Rangef RANGEF_EVERYTHING = { -float::inf, float::inf };
<*
 The inverse of EVERYTHING: stretches from positive infinity to negative infinity.
 Contains nothing (Rust: `Rangef::NOTHING`).
*>
const Rangef RANGEF_NOTHING = { float::inf, -float::inf };

<* The length of the range, i.e. `max - min`. *>
fn float Rangef.span(self) => self.max - self.min;
<* The center of the range. *>
fn float Rangef.center(self) => (self.min + self.max) * 0.5f;
<* Inclusive containment test. *>
fn bool Rangef.contains(self, float x) => self.min <= x && x <= self.max;
<* Equivalent to `x.clamp(min, max)`. *>
fn float Rangef.clamp(self, float x) => math::max(self.min, math::min(x, self.max));
<* Flip the min and the max (Rust: `Rangef::flipped`). *>
fn Rangef Rangef.flipped(self) => { self.max, self.min };
<* Flip the min and the max. Same as `flipped` (Rust's deprecated `Rangef::flip`). *>
fn Rangef Rangef.flip(self) => self.flipped();
<* Flip `min` and `max` if needed, so that `min <= max` after (Rust: `Rangef::as_positive`). *>
fn Rangef Rangef.as_positive(self) => { math::min(self.min, self.max), math::max(self.min, self.max) };
<* Scale both ends (Rust: `Rangef * f32` and `f32 * Rangef`). *>
fn Rangef Rangef.mul_f32(self, float factor) @operator_s(*) => { self.min * factor, self.max * factor };
<* Divide both ends (Rust: `Rangef / f32`). *>
fn Rangef Rangef.div_f32(self, float factor) @operator(/) => { self.min / factor, self.max / factor };
<* Shrink by this much on each side, keeping the center. *>
fn Rangef Rangef.shrink(self, float amnt) => { self.min + amnt, self.max - amnt };
<* Expand by this much on each side, keeping the center. *>
fn Rangef Rangef.expand(self, float amnt) => { self.min - amnt, self.max + amnt };
<* True if `min < max`. *>
fn bool Rangef.is_positive(self) => self.min < self.max;
<*
 The overlap of two ranges, i.e. the range that is contained by both.

 If the ranges do not overlap, returns a range with `span() < 0.0`.

 ```
 rangef::new(0.0, 10.0).intersection(rangef::new(5.0, 15.0))  // { 5.0, 10.0 }
 rangef::new(0.0, 10.0).intersection(rangef::new(10.0, 20.0)) // { 10.0, 10.0 }
 ```
*>
fn Rangef Rangef.intersection(self, Rangef o) => { math::max(self.min, o.min), math::min(self.max, o.max) };
<*
 Do the two ranges intersect?

 ```
 rangef::new(0.0, 10.0).intersects(rangef::new(10.0, 20.0)) // true
 rangef::new(0.0, 10.0).intersects(rangef::new(20.0, 30.0)) // false
 ```
*>
fn bool Rangef.intersects(self, Rangef o) => o.min <= self.max && self.min <= o.max;
<*
 The smallest range that contains both ranges (Rust: `Rangef::union`; `union` is a C3 keyword).

 If the ranges do not overlap, the gap between them is included too.

 ```
 rangef::new(0.0, 10.0).union_(rangef::new(20.0, 30.0)) // { 0.0, 30.0 }
 rangef::NOTHING.union_(rangef::point(3.0))             // { 3.0, 3.0 }
 ```
*>
fn Rangef Rangef.union_(self, Rangef o) => { math::min(self.min, o.min), math::max(self.max, o.max) };

<*
 A rectangular region of space.

 Usually a `Rect` has a positive (or zero) size, and then `min <= max`.
 In these cases `min` is the left-top corner and `max` is the right-bottom corner.

 A rectangle is allowed to have a negative size, which happens when the order
 of `min` and `max` are swapped. These are usually a sign of an error.

 Normally the unit is points (logical pixels) in screen space coordinates. Y grows downwards.

 There is no obvious default value: `rect::ZERO` may seem reasonable, but when used as a bounding box,
 `rect::NOTHING` is a better default, so be explicit instead. (A zero-initialized C3 `Rect` is `ZERO`.)
*>
struct Rect
{
	<* One of the corners of the rectangle, usually the left top one. *>
	Pos2 min;
	<* The other corner, opposing `min`. Usually the right bottom one. *>
	Pos2 max;
}

<* Infinite rectangle that contains every point (Rust: `Rect::EVERYTHING`). *>
const Rect RECT_EVERYTHING = { { -float::inf, -float::inf }, { float::inf, float::inf } };
<*
 The inverse of EVERYTHING: stretches from positive infinity to negative infinity.
 Contains no points.

 This is useful as the seed for bounding boxes:
 ```
 Rect r = rect::NOTHING;
 r.extend_with({ 2, 1 });
 r.extend_with({ 0, 3 });
 // r == rect::from_min_max({ 0, 1 }, { 2, 3 })
 ```
*>
const Rect RECT_NOTHING = { { float::inf, float::inf }, { -float::inf, -float::inf } };
<* An invalid `Rect` filled with NaN (Rust: `Rect::NAN`). *>
const Rect RECT_NAN = { { float::nan, float::nan }, { float::nan, float::nan } };
<* A `Rect` filled with zeroes (Rust: `Rect::ZERO`). *>
const Rect RECT_ZERO = { { 0, 0 }, { 0, 0 } };


<* `max.x - min.x`. Note: this can be negative. *>
fn float Rect.width(&self) => self.max.x - self.min.x;
<* `max.y - min.y`. Note: this can be negative. *>
fn float Rect.height(&self) => self.max.y - self.min.y;
<* `rect.size() == { rect.width(), rect.height() }` *>
fn Vec2 Rect.size(&self) => self.max - self.min;
<* The center point. *>
fn Pos2 Rect.center(&self) => (self.min + self.max) * 0.5f;
<*
 Width times height. Negative sides count as zero, so this is never negative.
*>
fn float Rect.area(&self) => math::max(self.width(), 0.0f) * math::max(self.height(), 0.0f);
<*
 Width / height

 * `aspect_ratio < 1`: portrait / high
 * `aspect_ratio = 1`: square
 * `aspect_ratio > 1`: landscape / wide
*>
fn float Rect.aspect_ratio(&self) => self.width() / self.height();
<* The left edge, `min.x`. *>
fn float Rect.left(&self) => self.min.x;
<* The right edge, `max.x`. *>
fn float Rect.right(&self) => self.max.x;
<* The top edge, `min.y`. *>
fn float Rect.top(&self) => self.min.y;
<* The bottom edge, `max.y`. *>
fn float Rect.bottom(&self) => self.max.y;
<* The top-left corner. *>
fn Pos2 Rect.left_top(&self) => self.min;
<* The top-right corner. *>
fn Pos2 Rect.right_top(&self) => { self.max.x, self.min.y };
<* The bottom-left corner. *>
fn Pos2 Rect.left_bottom(&self) => { self.min.x, self.max.y };
<* The bottom-right corner. *>
fn Pos2 Rect.right_bottom(&self) => self.max;
<* Middle of the top edge. *>
fn Pos2 Rect.center_top(&self) => { self.center().x, self.min.y };
<* Middle of the bottom edge. *>
fn Pos2 Rect.center_bottom(&self) => { self.center().x, self.max.y };
<* Middle of the left edge. *>
fn Pos2 Rect.left_center(&self) => { self.min.x, self.center().y };
<* Middle of the right edge. *>
fn Pos2 Rect.right_center(&self) => { self.max.x, self.center().y };
<* The horizontal extent. *>
fn Rangef Rect.x_range(&self) => { self.min.x, self.max.x };
<* The vertical extent. *>
fn Rangef Rect.y_range(&self) => { self.min.y, self.max.y };
<* The vertical extent from bottom to top (flipped). *>
fn Rangef Rect.bottom_up_range(&self) => { self.max.y, self.min.y };

<* Change the width, keeping `min`. *>
fn void Rect.set_width(&self, float w) { self.max.x = self.min.x + w; }
<* Change the height, keeping `min`. *>
fn void Rect.set_height(&self, float h) { self.max.y = self.min.y + h; }
<* Set `min.x`. *>
fn void Rect.set_left(&self, float x) { self.min.x = x; }
<* Set `max.x`. *>
fn void Rect.set_right(&self, float x) { self.max.x = x; }
<* Set `min.y`. *>
fn void Rect.set_top(&self, float y) { self.min.y = y; }
<* Set `max.y`. *>
fn void Rect.set_bottom(&self, float y) { self.max.y = y; }
<* Move the rectangle so that it is centered on `center`, keeping the size. *>
fn void Rect.set_center(&self, Pos2 center) { *self = self.translate(center - self.center()); }

<* `min <= max` on both axes (may still be zero-sized). *>
fn bool Rect.is_non_negative(&self) => self.min.x <= self.max.x && self.min.y <= self.max.y;
<* `width > 0 && height > 0` *>
fn bool Rect.is_positive(&self) => self.min.x < self.max.x && self.min.y < self.max.y;
<* `width < 0 || height < 0`: the rectangle is "inside out" on at least one axis. *>
fn bool Rect.is_negative(&self) => self.max.x < self.min.x || self.max.y < self.min.y;
<* True if all members are also finite. *>
fn bool Rect.is_finite(&self) => self.min.is_finite() && self.max.is_finite();
<* True if any member is NaN. *>
fn bool Rect.any_nan(&self) => self.min.any_nan() || self.max.any_nan();
<* Exact equality (Rust: `==`). *>
fn bool Rect.eq(&self, Rect other) => self.min.eq(other.min) && self.max.eq(other.max);

<* Inclusive containment test. *>
fn bool Rect.contains(&self, Pos2 p) => self.min.x <= p.x && p.x <= self.max.x && self.min.y <= p.y && p.y <= self.max.y;
<* True if `o` lies entirely inside. *>
fn bool Rect.contains_rect(&self, Rect o) => self.contains(o.min) && self.contains(o.max);
<* True if the two rectangles overlap. *>
fn bool Rect.intersects(&self, Rect o)
	=> self.min.x <= o.max.x && o.min.x <= self.max.x && self.min.y <= o.max.y && o.min.y <= self.max.y;

<*
 The intersection of two `Rect`, i.e. the area covered by both.
 (May be negative if they do not intersect.)
*>
fn Rect Rect.intersect(&self, Rect o) => { math::max(self.min, o.min), math::min(self.max, o.max) };
<*
 The union of two bounding rectangles, i.e. the minimum `Rect` that contains both input rectangles
 (Rust: `Rect::union` and `|`; `union` is a C3 keyword).
*>
fn Rect Rect.union_(&self, Rect o) @operator(|) => { math::min(self.min, o.min), math::max(self.max, o.max) };
<* Expand the rectangle to contain the point. *>
fn void Rect.extend_with(&self, Pos2 p)
{
	self.min = math::min(self.min, p);
	self.max = math::max(self.max, p);
}
<* Expand to include the given x coordinate. *>
fn void Rect.extend_with_x(&self, float x)
{
	self.min.x = math::min(self.min.x, x);
	self.max.x = math::max(self.max.x, x);
}
<* Expand to include the given y coordinate. *>
fn void Rect.extend_with_y(&self, float y)
{
	self.min.y = math::min(self.min.y, y);
	self.max.y = math::max(self.max.y, y);
}

<* Expand by this much in each direction, keeping the center (shrinks if negative). *>
fn Rect Rect.expand(&self, float amnt) => self.expand2({ amnt, amnt });
<* Expand by this much in each direction, keeping the center: `amnt.x` horizontally, `amnt.y` vertically. *>
fn Rect Rect.expand2(&self, Vec2 amnt) => { self.min - amnt, self.max + amnt };
<* Shrink by this much in each direction, keeping the center. *>
fn Rect Rect.shrink(&self, float amnt) => self.expand(-amnt);
<* Shrink by this much in each direction, keeping the center: `amnt.x` horizontally, `amnt.y` vertically. *>
fn Rect Rect.shrink2(&self, Vec2 amnt) => self.expand2(-amnt);
<* Move the rectangle by `delta`. *>
fn Rect Rect.translate(&self, Vec2 delta) => { self.min + delta, self.max + delta };
<* Scale up by this factor in each direction, keeping the center. *>
fn Rect Rect.scale_from_center(&self, float factor) => rect::from_center_size(self.center(), self.size() * factor);
<* Scale up by this factor in each direction, keeping the center (Rust: `Rect::scale_from_center2`). *>
fn Rect Rect.scale_from_center2(&self, Vec2 scale_factor) => rect::from_center_size(self.center(), self.size() * scale_factor);
<*
 Rotate the bounds (will expand the `Rect`): the bounding box of this rectangle rotated (and scaled)
 by `rot` around the origin (Rust: `Rect::rotate_bb`).
*>
fn Rect Rect.rotate_bb(&self, Rot2 rot)
{
	Vec2 a = rot * self.left_top();
	Vec2 b = rot * self.right_top();
	Vec2 c = rot * self.left_bottom();
	Vec2 d = rot * self.right_bottom();
	return { math::min(math::min(a, b), math::min(c, d)), math::max(math::max(a, b), math::max(c, d)) };
}
<* Floor the rect coordinates. *>
fn Rect Rect.floor(&self) => { self.min.floor(), self.max.floor() };
<* Round the rect coordinates. *>
fn Rect Rect.round(&self) => { self.min.round(), self.max.round() };
<* Ceil the rect coordinates. *>
fn Rect Rect.ceil(&self) => { self.min.ceil(), self.max.ceil() };
<* Scale both corners (Rust: `Rect * f32` and `f32 * Rect`). *>
fn Rect Rect.mul_f32(self, float factor) @operator_s(*) => { self.min * factor, self.max * factor };
<* Divide both corners (Rust: `Rect / f32`). *>
fn Rect Rect.div_f32(self, float factor) @operator(/) => { self.min / factor, self.max / factor };
<*
 `[2, 1]` for wide screen, and `[1, 2]` for portrait, etc.
 At least one dimension = 1, the other >= 1.
 Returns the proportions required to letter-box a square view area.
*>
fn Vec2 Rect.square_proportions(&self)
{
	float w = self.width();
	float h = self.height();
	if (w > h) return { w / h, 1.0f };
	return { 1.0f, h / w };
}
<* Linearly interpolate self towards other rect. *>
fn Rect Rect.lerp_towards(&self, Rect other, float t) => { self.min.lerp(other.min, t), self.max.lerp(other.max, t) };
<*
 The extent along the given axis: `0` for x, `1` for y.

 Equivalent to `x_range()` for `axis == 0` and `y_range()` for `axis == 1`.

 @require axis < 2 : "axis must be 0 or 1"
*>
fn Rangef Rect.range_along(&self, sz axis) => axis == 0 ? self.x_range() : self.y_range();
<*
 The size along the given axis: `0` for x (width), `1` for y (height).

 Equivalent to `self.size()[axis]`.

 @require axis < 2 : "axis must be 0 or 1"
*>
fn float Rect.size_along(&self, sz axis) => self.size()[axis];
<* Pointer to `min.x` (Rust: `Rect::left_mut`). *>
fn float* Rect.left_mut(&self) => &self.min.x;
<* Pointer to `max.x` (Rust: `Rect::right_mut`). *>
fn float* Rect.right_mut(&self) => &self.max.x;
<* Pointer to `min.y` (Rust: `Rect::top_mut`). *>
fn float* Rect.top_mut(&self) => &self.min.y;
<* Pointer to `max.y` (Rust: `Rect::bottom_mut`). *>
fn float* Rect.bottom_mut(&self) => &self.max.y;

<*
 Does this Rect intersect the given ray from `o` (where `d` is normalized)?

 A ray that starts inside the rect will return `true`.
*>
fn bool Rect.intersects_ray(&self, Pos2 o, Vec2 d)
{
	float tmin = -float::inf;
	float tmax = float::inf;
	if (d.x != 0.0f)
	{
		float tx1 = (self.min.x - o.x) / d.x;
		float tx2 = (self.max.x - o.x) / d.x;
		tmin = math::max(tmin, math::min(tx1, tx2));
		tmax = math::min(tmax, math::max(tx1, tx2));
	}
	if (d.y != 0.0f)
	{
		float ty1 = (self.min.y - o.y) / d.y;
		float ty2 = (self.max.y - o.y) / d.y;
		tmin = math::max(tmin, math::min(ty1, ty2));
		tmax = math::min(tmax, math::max(ty1, ty2));
	}
	return 0.0f <= tmax && tmin <= tmax;
}

<*
 Where does a ray from the center intersect the rectangle?

 `d` is the direction of the ray and assumed to be normalized.
*>
fn Pos2 Rect.intersects_ray_from_center(&self, Vec2 d)
{
	float tmin = -float::inf;
	float tmax = float::inf;
	Pos2 center = self.center();
	for (sz i = 0; i < 2; i++)
	{
		float inv_d = 1.0f / -d[i];
		float t0 = (self.min[i] - center[i]) * inv_d;
		float t1 = (self.max[i] - center[i]) * inv_d;
		if (inv_d < 0.0f) @swap(t0, t1);
		tmin = math::max(tmin, t0);
		tmax = math::min(tmax, t1);
	}
	float t = math::min(tmax, tmin);
	return center + t * -d;
}

<*
 The parts of this `Rect` outside all of `others`, as rects that don't overlap (Rust: `Rect::subtract`,
 which returns a `Vec`). The slice is allocated with `allocator`; free it with it.

 It cuts the rect into horizontal bands at the top and bottom edges of `others`, and joins
 the parts of adjacent bands that span the same x-range, so the result is a few tall rects
 rather than many small ones.
*>
fn Rect[] Rect.subtract(&self, Allocator allocator, Rect[] others)
{
	@pool()
	{
		List{Rect} cut;
		cut.tinit();
		foreach (o : others)
		{
			Rect i = o.intersect(*self);
			if (i.is_positive()) cut.push(i);
		}
		List{float} ys;
		ys.tinit();
		ys.push(self.min.y);
		ys.push(self.max.y);
		foreach (o : cut.array_view())
		{
			ys.push(o.min.y);
			ys.push(o.max.y);
		}
		float[] yv = ys.array_view();
		sort::quicksort(yv, fn int(float a, float b) => a < b ? -1 : (a > b ? 1 : 0));
		sz n = 0;
		foreach (y : yv)
		{
			if (n == 0 || yv[n - 1] != y) yv[n++] = y;
		}
		List{Rect} parts;
		parts.tinit();
		List{Rect} open;
		open.tinit();
		for (sz bi = 0; bi + 1 < n; bi++)
		{
			float top = yv[bi];
			float bottom = yv[bi + 1];
			List{Rangef} cuts;
			cuts.tinit();
			foreach (o : cut.array_view())
			{
				if (o.min.y < bottom && top < o.max.y) cuts.push(o.x_range());
			}
			sort::quicksort(cuts.array_view(), fn int(Rangef a, Rangef b) => a.min < b.min ? -1 : (a.min > b.min ? 1 : 0));
			List{Rangef} in_band;
			in_band.tinit();
			float x = self.min.x;
			foreach (c : cuts.array_view())
			{
				if (x < c.min) in_band.push({ x, c.min });
				x = math::max(x, c.max);
			}
			if (x < self.max.x) in_band.push({ x, self.max.x });
			List{Rect} still_open;
			still_open.tinit();
			foreach (xr : in_band.array_view())
			{
				Rect part = rect::from_x_y_ranges(xr, { top, bottom });
				for (sz k = 0; k < open.len(); k++)
				{
					Rect above = open[k];
					if (above.min.x == xr.min && above.max.x == xr.max)
					{
						open.remove_unordered_at(k);
						part = above;
						part.max.y = bottom;
						break;
					}
				}
				still_open.push(part);
			}
			parts.push_all(open.array_view());
			open.clear();
			open.push_all(still_open.array_view());
		}
		parts.push_all(open.array_view());
		return parts.to_array(allocator);
	};
}

<*
 Return the given point clamped to be inside the rectangle.

 The rectangle should not be negative (Rust panics then; C3 does not check).
*>
fn Pos2 Rect.clamp(&self, Pos2 p) => math::max(self.min, math::min(p, self.max));

<* Linearly interpolate so that `[0, 0]` is `min` and `[1, 1]` is `max`. *>
fn Pos2 Rect.lerp_inside(&self, Vec2 t) => { lerp(self.min.x, self.max.x, t.x), lerp(self.min.y, self.max.y, t.y) };

<*
 The distance from the rect to the position.

 The distance is zero when the position is in the interior of the rectangle.

 Negative rectangles (see `is_negative`) always return `float::inf`.
*>
fn float Rect.distance_to_pos(&self, Pos2 p) => math::sqrt(self.distance_sq_to_pos(p));
<*
 The distance from the rect to the position, squared.

 The distance is zero when the position is in the interior of the rectangle.

 Negative rectangles (see `is_negative`) always return `float::inf`.
*>
fn float Rect.distance_sq_to_pos(&self, Pos2 p)
{
	if (self.is_negative()) return float::inf;
	float dx = p.x < self.min.x ? self.min.x - p.x : (p.x > self.max.x ? p.x - self.max.x : 0);
	float dy = p.y < self.min.y ? self.min.y - p.y : (p.y > self.max.y ? p.y - self.max.y : 0);
	return dx * dx + dy * dy;
}
<*
 Signed distance to the edge of the box.

 Negative inside the box.

 ```
 Rect r = rect::from_min_max({ 0, 0 }, { 1, 1 });
 r.signed_distance_to_pos({ 0.50, 0.50 }) // -0.50
 r.signed_distance_to_pos({ 0.75, 0.50 }) // -0.25
 r.signed_distance_to_pos({ 1.50, 0.50 }) //  0.50
 ```

 Negative rectangles (see `is_negative`) always return `float::inf`.
*>
fn float Rect.signed_distance_to_pos(&self, Pos2 p)
{
	if (self.is_negative()) return float::inf;
	Vec2 edge = (p - self.center()).abs() - self.size() * 0.5f;
	float inside = math::min(edge.max_elem(), 0.0f);
	Vec2 outside = math::max(edge, VEC2_ZERO);
	return inside + outside.length();
}

<*
 Rounded so that two adjacent rects that tile perfectly
 will continue to tile perfectly (Rust: `GuiRounding::round_to_pixels` for Rect).
*>
fn Rect Rect.round_to_pixels(&self, float pixels_per_point)
{
	return { (self.min * pixels_per_point).round() / pixels_per_point,
	         (self.max * pixels_per_point).round() / pixels_per_point };
}

<* Split rectangle in left and right halves. `t` is expected to be in the (0,1) range. *>
fn Rect[2] Rect.split_left_right_at_fraction(&self, float t)
{
	float x = lerp(self.min.x, self.max.x, t);
	return { { self.min, { x, self.max.y } }, { { x, self.min.y }, self.max } };
}
<*
 Split rectangle in top and bottom halves. `t` is expected to be in the (0,1) range (Rust: `Rect::split_top_bottom_at_fraction`).
*>
fn Rect[2] Rect.split_top_bottom_at_fraction(&self, float t) => self.split_top_bottom_at_y(lerp(self.min.y, self.max.y, t));
<* Split rectangle in top and bottom halves at the given `y` coordinate. *>
fn Rect[2] Rect.split_top_bottom_at_y(&self, float y)
{
	return { { self.min, { self.max.x, y } }, { { self.min.x, y }, self.max } };
}
<* Split rectangle in left and right halves at the given `x` coordinate. *>
fn Rect[2] Rect.split_left_right_at_x(&self, float x)
{
	return { { self.min, { x, self.max.y } }, { { x, self.min.y }, self.max } };
}

<* A copy with `min.x` replaced. *>
fn Rect Rect.with_min_x(self, float v) { self.min.x = v; return self; }
<* A copy with `max.x` replaced. *>
fn Rect Rect.with_max_x(self, float v) { self.max.x = v; return self; }
<* A copy with `min.y` replaced. *>
fn Rect Rect.with_min_y(self, float v) { self.min.y = v; return self; }
<* A copy with `max.y` replaced. *>
fn Rect Rect.with_max_y(self, float v) { self.max.y = v; return self; }

<* Formats as `[[x0 y0] - [x1 y1]]` (Rust: `Debug` / `Display`). *>
fn sz? Rect.to_format(&self, Formatter* f) @dynamic
{
	return f.printf("[[%.1f %.1f] - [%.1f %.1f]]", self.min.x, self.min.y, self.max.x, self.max.y);
}

// ---- Transforms

<*
 Linearly transforms positions from one `Rect` to another (Rust: `RectTransform`).

 It stores the rectangles, and therefore supports clamping and culling.
 Rust's `from()` / `to()` getters are the fields `.from` / `.to`.
*>
struct RectTransform
{
	Rect from;
	Rect to;
}

<* The scale factors. *>
fn Vec2 RectTransform.scale(&self) => self.to.size() / self.from.size();
<* The transform going the other way. *>
fn RectTransform RectTransform.inverse(&self) => { self.to, self.from };
<*
 Transforms the given coordinate in the `from` space to the `to` space
 (also `transform * pos`, like Rust's `Mul<Pos2>`).
*>
fn Pos2 RectTransform.transform_pos(&self, Pos2 p) @operator(*)
{
	return { remap(p.x, self.from.x_range(), self.to.x_range()), remap(p.y, self.from.y_range(), self.to.y_range()) };
}
<* Transforms the given rectangle in the `from` space to a rectangle in the `to` space. *>
fn Rect RectTransform.transform_rect(&self, Rect r)
	=> { self.transform_pos(r.min), self.transform_pos(r.max) };
<* Transforms the given coordinate in the `from` space to the `to` space, clamping if necessary. *>
fn Pos2 RectTransform.transform_pos_clamped(&self, Pos2 p)
{
	return { remap_clamp(p.x, self.from.x_range(), self.to.x_range()), remap_clamp(p.y, self.from.y_range(), self.to.y_range()) };
}

<*
 Linearly transforms positions via a translation, then a scaling (Rust: `TSTransform`).

 `TSTransform` first scales points with the scaling origin at `0, 0`
 (the top left corner), then translates them: `p * scaling + translation`.
*>
struct TSTransform
{
	<* Scaling applied first, scaled around (0, 0). *>
	float scaling;
	<* Translation amount, applied after scaling. *>
	Vec2 translation;
}

<* The transform that does nothing (Rust: `TSTransform::IDENTITY`). *>
const TSTransform TS_IDENTITY = { 1.0, { 0, 0 } };

<*
 Transforms the given coordinate (also `transform * pos`, Rust's `Mul<Pos2>`).

 ```
 TSTransform t = ts_transform::new({ 2, 3 }, 2.0);
 t.mul_pos({ 0, 0 }) // { 2, 3 }
 t.mul_pos({ 5, 1 }) // { 12, 5 }
 ```
*>
fn Pos2 TSTransform.mul_pos(&self, Pos2 p) @operator(*) => p * self.scaling + self.translation;
<*
 Transforms the given rectangle (also `transform * rect`, Rust's `Mul<Rect>`).

 ```
 Rect r = rect::from_min_max({ 5, 5 }, { 15, 10 });
 Rect out = ts_transform::new({ 1, 0 }, 3.0).mul_rect(r); // min { 16, 15 }, max { 46, 30 }
 ```
*>
fn Rect TSTransform.mul_rect(&self, Rect r) @operator(*) => { self.mul_pos(r.min), self.mul_pos(r.max) };
<* Is this a valid, invertible transform? True if the scaling is finite and non-zero and `translation.x` is finite. *>
fn bool TSTransform.is_valid(&self) => math::is_finite(self.scaling) && math::is_finite(self.translation.x) && self.scaling != 0.0f;
<*
 Inverts the transform.

 ```
 TSTransform t = ts_transform::new({ 2, 3 }, 2.0);
 TSTransform inv = t.inverse();
 inv.mul_pos({ 2, 3 })  // { 0, 0 }
 inv.mul_pos({ 12, 5 }) // { 5, 1 }
 // t.inverse().inverse() == t
 ```
*>
fn TSTransform TSTransform.inverse(&self) => { 1.0f / self.scaling, -self.translation / self.scaling };
<*
 Applies the right hand side transform, then the left hand side: `self * o` applies `o` first
 (also the C3 `*` operator).

 ```
 TSTransform t1 = ts_transform::new({ 1, 0 }, 2.0);
 TSTransform t2 = ts_transform::new({ -1, -1 }, 3.0);
 // t2 * t1 == ts_transform::new({ 2, -1 }, 6.0)
 ```
*>
fn TSTransform TSTransform.mul(&self, TSTransform o) @operator(*) => { self.scaling * o.scaling, self.translation + o.translation * self.scaling };

<* Associated items of `Rect`: `rect::from_min_size(..)`, `rect::EVERYTHING`, ... mirror Rust's `Rect::from_min_size`. *>
module emath::rect;
import emath, std::math @norecurse;

<* Infinite rectangle that contains every point (Rust: `Rect::EVERYTHING`). *>
const Rect EVERYTHING = emath::RECT_EVERYTHING;
<*
 The inverse of `EVERYTHING`: stretches from positive infinity to negative infinity.
 Contains no points. This is useful as the seed for bounding boxes (Rust: `Rect::NOTHING`).
*>
const Rect NOTHING = emath::RECT_NOTHING;
<* An invalid `Rect` filled with NaN (Rust: `Rect::NAN`). *>
const Rect NAN = emath::RECT_NAN;
<* A `Rect` filled with zeroes (Rust: `Rect::ZERO`). *>
const Rect ZERO = emath::RECT_ZERO;

<* Rectangle from its corners (Rust: `Rect::from_min_max`). *>
fn Rect from_min_max(Pos2 min, Pos2 max) => { min, max };
<* Left-top corner plus a size (stretching right-down) (Rust: `Rect::from_min_size`). *>
fn Rect from_min_size(Pos2 min, Vec2 size) => { min, min + size };
<* Rectangle from its center and size (Rust: `Rect::from_center_size`). *>
fn Rect from_center_size(Pos2 center, Vec2 size) => { center - size * 0.5f, center + size * 0.5f };
<* Rectangle from its x and y ranges (Rust: `Rect::from_x_y_ranges`). *>
fn Rect from_x_y_ranges(Rangef x, Rangef y) => { { x.min, y.min }, { x.max, y.max } };
<* Returns the bounding rectangle of the two points. *>
fn Rect from_two_pos(Pos2 a, Pos2 b) => { math::min(a, b), math::max(a, b) };
<* A zero-sized rect at a specific point. *>
fn Rect from_pos(Pos2 p) => { p, p };
<* Bounding-box around the points. *>
fn Rect from_points(Pos2[] points)
{
	Rect r = NOTHING;
	foreach (p : points) r.extend_with(p);
	return r;
}
<* A `Rect` that contains every point to the right of the given X coordinate (Rust: `Rect::everything_right_of`). *>
fn Rect everything_right_of(float left_x) { Rect r = EVERYTHING; r.set_left(left_x); return r; }
<* A `Rect` that contains every point to the left of the given X coordinate (Rust: `Rect::everything_left_of`). *>
fn Rect everything_left_of(float right_x) { Rect r = EVERYTHING; r.set_right(right_x); return r; }
<* A `Rect` that contains every point below a certain y coordinate (Rust: `Rect::everything_below`). *>
fn Rect everything_below(float top_y) { Rect r = EVERYTHING; r.set_top(top_y); return r; }
<* A `Rect` that contains every point above a certain y coordinate (Rust: `Rect::everything_above`). *>
fn Rect everything_above(float bottom_y) { Rect r = EVERYTHING; r.set_bottom(bottom_y); return r; }

<* Associated items of `Rangef`. *>
module emath::rangef;
import emath;

<* Infinite range that contains everything, from -∞ to +∞, inclusive (Rust: `Rangef::EVERYTHING`). *>
const Rangef EVERYTHING = emath::RANGEF_EVERYTHING;
<*
 The inverse of `EVERYTHING`: stretches from positive infinity to negative infinity.
 Contains nothing (Rust: `Rangef::NOTHING`).
*>
const Rangef NOTHING = emath::RANGEF_NOTHING;
<* An invalid range filled with NaN (Rust: `Rangef::NAN`). *>
const Rangef NAN = { float::nan, float::nan };

<* The range `min..=max` (Rust: `Rangef::new`). *>
fn Rangef new(float min, float max) => { min, max };
<* A zero-span range at `v` (Rust: `Rangef::point`). *>
fn Rangef point(float v) => { v, v };


<* Associated items of `RectTransform`. *>
module emath::rect_transform;
import emath;

<* The transform mapping `from` onto `to` (Rust: `RectTransform::from_to`). *>
fn RectTransform from_to(Rect from, Rect to) => { from, to };
<* The transform mapping a rectangle onto itself (Rust: `RectTransform::identity`). *>
fn RectTransform identity(Rect from_and_to) => { from_and_to, from_and_to };


<* Associated items of `TSTransform`. *>
module emath::ts_transform;
import emath;

<* Rust: `TSTransform::IDENTITY`. *>
const TSTransform IDENTITY = emath::TS_IDENTITY;
<* Scale by `scaling`, then translate: `p * scaling + translation` (Rust: `TSTransform::new(translation, scaling)`). *>
fn TSTransform new(Vec2 translation, float scaling) => { scaling, translation };
<* Only a translation (Rust: `TSTransform::from_translation`). *>
fn TSTransform from_translation(Vec2 translation) => { 1.0f, translation };
<* Only a uniform scaling (Rust: `TSTransform::from_scaling`). *>
fn TSTransform from_scaling(float scaling) => { scaling, { 0, 0 } };
