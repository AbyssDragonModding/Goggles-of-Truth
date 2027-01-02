<* Corner rounding of rectangles (Rust: `epaint::{CornerRadius, CornerRadiusF32}`). *>
module epaint;
import emath, std::math @norecurse;

<* Clamp to 0..=255, like Rust's saturating u8 arithmetic and saturating `f32 as u8` (NaN becomes 0). *>
macro char sat_u8(x)
{
	$if types::is_float($Typeof(x)):
		if (!(x > 0)) return 0;
		if (x >= 255) return 255;
		return (char)x;
	$else
		return x <= 0 ? 0 : x >= 255 ? 255 : (char)x;
	$endif
}

<* Clamp to -128..=127, like Rust's saturating i8 arithmetic and saturating `f32 as i8` (NaN becomes 0). *>
macro ichar sat_i8(x)
{
	$if types::is_float($Typeof(x)):
		if (math::is_nan(x)) return 0;
		if (x <= -128) return -128;
		if (x >= 127) return 127;
		return (ichar)x;
	$else
		return x <= -128 ? -128 : x >= 127 ? 127 : (ichar)x;
	$endif
}

<*
 How rounded the corners of things should be.

 This specifies the _corner radius_ of the underlying geometric shape (e.g. rectangle).
 If there is a stroke, then the stroke will have an inner and outer corner radius
 which will depend on its width and `StrokeKind`.

 The rounding uses `u8` (`char`) to save space, so the amount of rounding is limited to integers in `[0, 255]`.
 For calculations, you may want to use `CornerRadiusF32` instead.

 Operators (saturating): `cr + cr`, `cr + (char)n`, `cr - cr`, `cr - (char)n`, `cr * f`, `cr / f` and their `op=` forms.
*>
struct CornerRadius
{
	<*
	 Radius of the rounding of the North-West (left top) corner.
	*>
	char nw;
	<*
	 Radius of the rounding of the North-East (right top) corner.
	*>
	char ne;
	<*
	 Radius of the rounding of the South-West (left bottom) corner.
	*>
	char sw;
	<*
	 Radius of the rounding of the South-East (right bottom) corner.
	*>
	char se;
}

<* No rounding on any corner (Rust: `CornerRadius::ZERO`; also `corner_radius::ZERO`). *>
const CornerRadius CORNER_RADIUS_ZERO = { 0, 0, 0, 0 };

<* Do all corners have the same rounding? *>
fn bool CornerRadius.is_same(self) => self.nw == self.ne && self.nw == self.sw && self.nw == self.se;
<* True if all corners are sharp (not in Rust: `cr == CornerRadius::ZERO`). *>
fn bool CornerRadius.is_zero(self) => self.nw == 0 && self.ne == 0 && self.sw == 0 && self.se == 0;
<* Make sure each corner has a rounding of at least this. *>
fn CornerRadius CornerRadius.at_least(self, char min)
	=> { math::max(self.nw, min), math::max(self.ne, min), math::max(self.sw, min), math::max(self.se, min) };
<* Make sure each corner has a rounding of at most this. *>
fn CornerRadius CornerRadius.at_most(self, char max)
	=> { math::min(self.nw, max), math::min(self.ne, max), math::min(self.sw, max), math::min(self.se, max) };
<* Average rounding of the corners. *>
fn float CornerRadius.average(&self) => ((float)self.nw + (float)self.ne + (float)self.sw + (float)self.se) * 0.25f;
<* Equality (Rust: `PartialEq`). *>
fn bool CornerRadius.eq(self, CornerRadius o) @operator(==) => self.nw == o.nw && self.ne == o.ne && self.sw == o.sw && self.se == o.se;

<* `CornerRadius + CornerRadius`, saturating. *>
fn CornerRadius CornerRadius.add(self, CornerRadius o) @operator(+)
	=> { sat_u8((int)self.nw + o.nw), sat_u8((int)self.ne + o.ne), sat_u8((int)self.sw + o.sw), sat_u8((int)self.se + o.se) };
<* `CornerRadius + u8`, saturating. *>
fn CornerRadius CornerRadius.add_u8(self, char v) @operator(+)
	=> { sat_u8((int)self.nw + v), sat_u8((int)self.ne + v), sat_u8((int)self.sw + v), sat_u8((int)self.se + v) };
<* `CornerRadius - CornerRadius`, saturating. *>
fn CornerRadius CornerRadius.sub(self, CornerRadius o) @operator(-)
	=> { sat_u8((int)self.nw - o.nw), sat_u8((int)self.ne - o.ne), sat_u8((int)self.sw - o.sw), sat_u8((int)self.se - o.se) };
<* `CornerRadius - u8`, saturating. *>
fn CornerRadius CornerRadius.sub_u8(self, char v) @operator(-)
	=> { sat_u8((int)self.nw - v), sat_u8((int)self.ne - v), sat_u8((int)self.sw - v), sat_u8((int)self.se - v) };
<* `CornerRadius * f32` (each corner cast back to u8, saturating). *>
fn CornerRadius CornerRadius.mul_f32(self, float f) @operator(*)
	=> { sat_u8(self.nw * f), sat_u8(self.ne * f), sat_u8(self.sw * f), sat_u8(self.se * f) };
<* `CornerRadius / f32` (each corner cast back to u8, saturating). *>
fn CornerRadius CornerRadius.div_f32(self, float f) @operator(/)
	=> { sat_u8(self.nw / f), sat_u8(self.ne / f), sat_u8(self.sw / f), sat_u8(self.se / f) };

<* Constructors of `CornerRadius` (Rust: `CornerRadius::...`). *>
module epaint::corner_radius;
import epaint, emath, std::math @norecurse;

<* No rounding on any corner (Rust: `CornerRadius::ZERO`). *>
const CornerRadius ZERO = epaint::CORNER_RADIUS_ZERO;

<* Same rounding on all four corners (Rust: `CornerRadius::same`). *>
fn CornerRadius same(char radius) => { radius, radius, radius, radius };

<* Rust `From<f32> for CornerRadius`: the radius rounded to the nearest integer (saturating). *>
fn CornerRadius from_f32(float radius) => same(epaint::sat_u8(math::round(radius)));

<* Rust `From<CornerRadiusF32> for CornerRadius`: each corner rounded (saturating). *>
fn CornerRadius from_f32s(CornerRadiusF32 cr)
	=> { epaint::sat_u8(math::round(cr.nw)), epaint::sat_u8(math::round(cr.ne)), epaint::sat_u8(math::round(cr.sw)), epaint::sat_u8(math::round(cr.se)) };

<* Rust `impl Into<CornerRadius>`: accepts a `CornerRadius`, `CornerRadiusF32`, an integer (`u8`) or a float. *>
macro CornerRadius from(x)
{
	$switch:
		$case $Typeof(x) == CornerRadius: return x;
		$case $Typeof(x) == CornerRadiusF32: return from_f32s(x);
		$case types::is_float($Typeof(x)): return from_f32(x);
		$default: return same((char)x);
	$endswitch
}

// ---------------------------------------------------------------------------

module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

<*
 How rounded the corners of things should be, in `f32`.

 This is used for calculations, but storage is usually done with the more compact `CornerRadius`.
 Operators: `+`/`-` (saturating at zero, also `+= f`/`-= f`), `* f`, `/ f`.
*>
struct CornerRadiusF32
{
	<*
	 Radius of the rounding of the North-West (left top) corner.
	*>
	float nw;
	<*
	 Radius of the rounding of the North-East (right top) corner.
	*>
	float ne;
	<*
	 Radius of the rounding of the South-West (left bottom) corner.
	*>
	float sw;
	<*
	 Radius of the rounding of the South-East (right bottom) corner.
	*>
	float se;
}

<* Do all corners have the same rounding? *>
fn bool CornerRadiusF32.is_same(&self) => self.nw == self.ne && self.nw == self.sw && self.nw == self.se;
<* Make sure each corner has a rounding of at least this. *>
fn CornerRadiusF32 CornerRadiusF32.at_least(&self, float min)
	=> { math::max(self.nw, min), math::max(self.ne, min), math::max(self.sw, min), math::max(self.se, min) };
<* Make sure each corner has a rounding of at most this. *>
fn CornerRadiusF32 CornerRadiusF32.at_most(&self, float max)
	=> { math::min(self.nw, max), math::min(self.ne, max), math::min(self.sw, max), math::min(self.se, max) };
<* Set the rounding of the two east (right) corners. *>
fn CornerRadiusF32 CornerRadiusF32.with_east(self, float radius) { self.ne = radius; self.se = radius; return self; }
<* Set the rounding of the two north (top) corners. *>
fn CornerRadiusF32 CornerRadiusF32.with_north(self, float radius) { self.nw = radius; self.ne = radius; return self; }
<* Set the rounding of the two south (bottom) corners. *>
fn CornerRadiusF32 CornerRadiusF32.with_south(self, float radius) { self.sw = radius; self.se = radius; return self; }
<* Set the rounding of the two west (left) corners. *>
fn CornerRadiusF32 CornerRadiusF32.with_west(self, float radius) { self.nw = radius; self.sw = radius; return self; }
<* Equality (Rust: `PartialEq`). *>
fn bool CornerRadiusF32.eq(self, CornerRadiusF32 o) @operator(==) => self.nw == o.nw && self.ne == o.ne && self.sw == o.sw && self.se == o.se;

<* `+`: saturates at zero, no corner radius will go negative. *>
fn CornerRadiusF32 CornerRadiusF32.add(self, CornerRadiusF32 o) @operator(+)
	=> { math::max(self.nw + o.nw, 0.0f), math::max(self.ne + o.ne, 0.0f), math::max(self.sw + o.sw, 0.0f), math::max(self.se + o.se, 0.0f) };
<* `+= f32`: adds `same(f)`, saturating at zero. *>
fn CornerRadiusF32 CornerRadiusF32.add_assign_f32(&self, float f) @operator(+=)
{
	*self = self.add(corner_radius_f32::same(f));
	return *self;
}
<* `-`: saturates at zero, no corner radius will go negative. *>
fn CornerRadiusF32 CornerRadiusF32.sub(self, CornerRadiusF32 o) @operator(-)
	=> { math::max(self.nw - o.nw, 0.0f), math::max(self.ne - o.ne, 0.0f), math::max(self.sw - o.sw, 0.0f), math::max(self.se - o.se, 0.0f) };
<* `-= f32`: subtracts `same(f)`, saturating at zero. *>
fn CornerRadiusF32 CornerRadiusF32.sub_assign_f32(&self, float f) @operator(-=)
{
	*self = self.sub(corner_radius_f32::same(f));
	return *self;
}
<* `CornerRadiusF32 * f32`. *>
fn CornerRadiusF32 CornerRadiusF32.mul_f32(self, float f) @operator(*) => { self.nw * f, self.ne * f, self.sw * f, self.se * f };
<* `CornerRadiusF32 / f32`. *>
fn CornerRadiusF32 CornerRadiusF32.div_f32(self, float f) @operator(/) => { self.nw / f, self.ne / f, self.sw / f, self.se / f };

<* Constructors of `CornerRadiusF32` (Rust: `CornerRadiusF32::...`). *>
module epaint::corner_radius_f32;
import epaint;

<* No rounding on any corner (Rust: `CornerRadiusF32::ZERO`). *>
const CornerRadiusF32 ZERO = { 0, 0, 0, 0 };

<* Same rounding on all four corners (Rust: `CornerRadiusF32::same`, also `From<f32>`). *>
fn CornerRadiusF32 same(float radius) => { radius, radius, radius, radius };

<* Rust `From<CornerRadius> for CornerRadiusF32`. *>
fn CornerRadiusF32 from_u8s(CornerRadius cr) => { cr.nw, cr.ne, cr.sw, cr.se };

<* Rust `impl Into<CornerRadiusF32>`: accepts a `CornerRadiusF32`, `CornerRadius` or a number (same on all corners). *>
macro CornerRadiusF32 from(x)
{
	$switch:
		$case $Typeof(x) == CornerRadiusF32: return x;
		$case $Typeof(x) == CornerRadius: return from_u8s(x);
		$default: return same((float)x);
	$endswitch
}
