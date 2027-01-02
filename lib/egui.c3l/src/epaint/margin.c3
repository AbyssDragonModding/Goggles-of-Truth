<* Margins around rectangles (Rust: `epaint::{Margin, MarginF32}`). *>
module epaint;
import emath, std::math @norecurse;

<*
 A value for all four sides of a rectangle, often used to express padding or spacing.

 Can be added and subtracted to/from `Rect`s: `rect + margin`, `rect - margin`.
 Negative margins are possible, but may produce weird behavior. Use with care.

 All values are stored as `i8` (`ichar`) to keep the size of `Margin` small.
 If you want floats, use `MarginF32` instead.

 Operators (saturating): `m + m`, `m + (ichar)n`, `m - m`, `m - (ichar)n`, `m * f`, `m / f` (rounded), and their `op=` forms.
*>
struct Margin
{
	ichar left;
	ichar right;
	ichar top;
	ichar bottom;
}

<* Rust: `Margin::ZERO` (also `margin::ZERO`). *>
const Margin MARGIN_ZERO = { 0, 0, 0, 0 };

<* Left margin, as `f32`. *>
fn float Margin.leftf(self) => self.left;
<* Right margin, as `f32`. *>
fn float Margin.rightf(self) => self.right;
<* Top margin, as `f32`. *>
fn float Margin.topf(self) => self.top;
<* Bottom margin, as `f32`. *>
fn float Margin.bottomf(self) => self.bottom;
<*
 Total margins on both sides.
*>
fn Vec2 Margin.sum(self) => { self.leftf() + self.rightf(), self.topf() + self.bottomf() };
<* The left and top margins as a vector. *>
fn Vec2 Margin.left_top(self) => { self.leftf(), self.topf() };
<* The right and bottom margins as a vector. *>
fn Vec2 Margin.right_bottom(self) => { self.rightf(), self.bottomf() };

<*
 Keep the margins on the axes where `gate` is `true`, and zero them on the others.

 `gate.x` is for `left` and `right`, and `gate.y` is for `top` and `bottom`.
*>
fn Margin Margin.gate_xy(self, Vec2b gate)
	=> { gate.x ? self.left : 0, gate.x ? self.right : 0, gate.y ? self.top : 0, gate.y ? self.bottom : 0 };

<* Are the margins on every side the same? *>
fn bool Margin.is_same(self) => self.left == self.right && self.left == self.top && self.left == self.bottom;
<* Equality (Rust: `PartialEq`). *>
fn bool Margin.eq(self, Margin o) @operator(==) => self.left == o.left && self.right == o.right && self.top == o.top && self.bottom == o.bottom;

<* Grow `r` by the margins (same as `r + margin`). *>
fn Rect Margin.expand_rect(self, Rect r) => r + self;
<* Shrink `r` by the margins (same as `r - margin`). *>
fn Rect Margin.shrink_rect(self, Rect r) => r - self;

<* `Margin + Margin`, saturating. *>
fn Margin Margin.add(self, Margin o) @operator(+)
	=> { sat_i8((int)self.left + o.left), sat_i8((int)self.right + o.right), sat_i8((int)self.top + o.top), sat_i8((int)self.bottom + o.bottom) };
<* `Margin + i8`, saturating. *>
fn Margin Margin.add_i8(self, ichar v) @operator(+)
	=> { sat_i8((int)self.left + v), sat_i8((int)self.right + v), sat_i8((int)self.top + v), sat_i8((int)self.bottom + v) };
<* `Margin - Margin`, saturating. *>
fn Margin Margin.sub(self, Margin o) @operator(-)
	=> { sat_i8((int)self.left - o.left), sat_i8((int)self.right - o.right), sat_i8((int)self.top - o.top), sat_i8((int)self.bottom - o.bottom) };
<* `Margin - i8`, saturating. *>
fn Margin Margin.sub_i8(self, ichar v) @operator(-)
	=> { sat_i8((int)self.left - v), sat_i8((int)self.right - v), sat_i8((int)self.top - v), sat_i8((int)self.bottom - v) };
<* `Margin * f32`, rounded (saturating). *>
fn Margin Margin.mul_f32(self, float v) @operator(*)
	=> { sat_i8(math::round(self.leftf() * v)), sat_i8(math::round(self.rightf() * v)), sat_i8(math::round(self.topf() * v)), sat_i8(math::round(self.bottomf() * v)) };
<* `Margin / f32`: `self * (1 / v)`. *>
fn Margin Margin.div_f32(self, float v) @operator(/) => self.mul_f32(1.0f / v);

<* `Rect + Margin`: grow the rectangle. *>
fn Rect Rect.add_margin(self, Margin margin) @operator(+) => { self.min - margin.left_top(), self.max + margin.right_bottom() };
<* `Rect - Margin`: shrink the rectangle. *>
fn Rect Rect.sub_margin(self, Margin margin) @operator(-) => { self.min + margin.left_top(), self.max - margin.right_bottom() };

<* Constructors of `Margin` (Rust: `Margin::...`). *>
module epaint::margin;
import epaint, emath, std::math @norecurse;

<* Rust: `Margin::ZERO`. *>
const Margin ZERO = epaint::MARGIN_ZERO;

<*
 The same margin on every side (Rust: `Margin::same`).
*>
fn Margin same(ichar margin) => { margin, margin, margin, margin };
<*
 Margins with the same size on opposing sides: `x` for left and right, `y` for top and bottom.
*>
fn Margin symmetric(ichar x, ichar y) => { x, x, y, y };

<* Rust `From<f32> for Margin`: the value rounded (saturating). *>
fn Margin from_f32(float v) => same(epaint::sat_i8(math::round(v)));
<*
 Rust `From<Vec2> for Margin`: `symmetric` of the rounded components (saturating).
*>
fn Margin from_vec2(Vec2 v) => symmetric(epaint::sat_i8(math::round(v.x)), epaint::sat_i8(math::round(v.y)));
<* Rust `From<MarginF32> for Margin`: each side cast to `i8` (truncating, saturating). *>
fn Margin from_f32s(MarginF32 m) => { epaint::sat_i8(m.left), epaint::sat_i8(m.right), epaint::sat_i8(m.top), epaint::sat_i8(m.bottom) };

<* Rust `impl Into<Margin>`: accepts a `Margin`, `MarginF32`, `Vec2`, `ichar[2]` (`[x, y]`), an integer (`i8`) or a float. *>
macro Margin from(x)
{
	$switch:
		$case $Typeof(x) == Margin: return x;
		$case $Typeof(x) == MarginF32: return from_f32s(x);
		$case $Typeof(x) == Vec2: return from_vec2(x);
		$case $Typeof(x) == ichar[2]: return symmetric(x[0], x[1]);
		$case types::is_float($Typeof(x)): return from_f32(x);
		$default: return same((ichar)x);
	$endswitch
}

// ---------------------------------------------------------------------------

module epaint;
import emath, std::math @norecurse;

<*
 A value for all four sides of a rectangle, often used to express padding or spacing, in `f32`.

 Can be added and subtracted to/from `Rect`s. For storage, use `Margin` instead.
 Operators: `m + m`, `m + f`, `m - m`, `m - f`, `m * f`, `m / f` and their `op=` forms.
*>
struct MarginF32
{
	float left;
	float right;
	float top;
	float bottom;
}

<* Total margins on both sides. *>
fn Vec2 MarginF32.sum(&self) => { self.left + self.right, self.top + self.bottom };
<* The left and top margins as a vector. *>
fn Vec2 MarginF32.left_top(&self) => { self.left, self.top };
<* The right and bottom margins as a vector. *>
fn Vec2 MarginF32.right_bottom(&self) => { self.right, self.bottom };
<* Are the margins on every side the same? *>
fn bool MarginF32.is_same(&self) => self.left == self.right && self.left == self.top && self.left == self.bottom;
<* Equality (Rust: `PartialEq`). *>
fn bool MarginF32.eq(self, MarginF32 o) @operator(==) => self.left == o.left && self.right == o.right && self.top == o.top && self.bottom == o.bottom;

<* `MarginF32 + MarginF32`. *>
fn MarginF32 MarginF32.add(self, MarginF32 o) @operator(+) => { self.left + o.left, self.right + o.right, self.top + o.top, self.bottom + o.bottom };
<* `MarginF32 + f32`. *>
fn MarginF32 MarginF32.add_f32(self, float v) @operator(+) => { self.left + v, self.right + v, self.top + v, self.bottom + v };
<* `MarginF32 - MarginF32`. *>
fn MarginF32 MarginF32.sub(self, MarginF32 o) @operator(-) => { self.left - o.left, self.right - o.right, self.top - o.top, self.bottom - o.bottom };
<* `MarginF32 - f32`. *>
fn MarginF32 MarginF32.sub_f32(self, float v) @operator(-) => { self.left - v, self.right - v, self.top - v, self.bottom - v };
<* `MarginF32 * f32`. *>
fn MarginF32 MarginF32.mul_f32(self, float v) @operator(*) => { self.left * v, self.right * v, self.top * v, self.bottom * v };
<* `MarginF32 / f32`. *>
fn MarginF32 MarginF32.div_f32(self, float v) @operator(/) => { self.left / v, self.right / v, self.top / v, self.bottom / v };

<* `Rect + MarginF32`: grow the rectangle. *>
fn Rect Rect.add_margin_f32(self, MarginF32 margin) @operator(+) => { self.min - margin.left_top(), self.max + margin.right_bottom() };
<* `Rect - MarginF32`: shrink the rectangle. *>
fn Rect Rect.sub_margin_f32(self, MarginF32 margin) @operator(-) => { self.min + margin.left_top(), self.max - margin.right_bottom() };

<* Constructors of `MarginF32` (Rust: `MarginF32::...`). *>
module epaint::margin_f32;
import epaint, emath;

<* Rust: `MarginF32::ZERO`. *>
const MarginF32 ZERO = { 0, 0, 0, 0 };

<* The same margin on every side (also Rust `From<f32>`). *>
fn MarginF32 same(float margin) => { margin, margin, margin, margin };
<* Margins with the same size on opposing sides (also Rust `From<Vec2>`). *>
fn MarginF32 symmetric(float x, float y) => { x, x, y, y };
<* Rust `From<Margin> for MarginF32`. *>
fn MarginF32 from_i8s(Margin m) => { m.left, m.right, m.top, m.bottom };

<* Rust `impl Into<MarginF32>`: accepts a `MarginF32`, `Margin`, `Vec2` or a number. *>
macro MarginF32 from(x)
{
	$switch:
		$case $Typeof(x) == MarginF32: return x;
		$case $Typeof(x) == Margin: return from_i8s(x);
		$case $Typeof(x) == Vec2: return symmetric(x.x, x.y);
		$default: return same((float)x);
	$endswitch
}
