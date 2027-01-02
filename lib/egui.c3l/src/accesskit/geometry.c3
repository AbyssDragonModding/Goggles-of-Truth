<*
 AccessKit geometry (accesskit/src/geometry.rs, derived from kurbo): `Affine`, `Point`, `Rect`, `Size`, `Vec2`.

 `Point`, `Size` and `Vec2` are distinct native `double[<2>]` vectors (`typedef`), so the vector operators
 (+ - * /, unary -, ==, `.x` / `.y`) work on each of them; they only mix after a cast, e.g.
 `(Point)((double[<2>])p + (double[<2>])v)`, or with the methods below (Rust's `Point + Vec2` is `Point.add_vec2`).
 Rust's `Size { width, height }` is `.x` / `.y` (and `Size.width()` / `Size.height()`).
 `Rect` keeps Rust's fields `x0 y0 x1 y1`; `Affine` keeps its six coefficients in `c`.
*>
module accesskit;
import std::io, std::math @norecurse, std::collections::list;

<* A 2D point. Derived from [kurbo](https://github.com/linebender/kurbo). (Rust: `accesskit::Point { x, y }`.) *>
typedef Point = double[<2>];

<* A 2D size. Derived from [kurbo](https://github.com/linebender/kurbo). (Rust: `accesskit::Size { width, height }`: `.x` / `.y`.) *>
typedef Size = double[<2>];

<* A 2D vector. Derived from [kurbo](https://github.com/linebender/kurbo). (Rust: `accesskit::Vec2 { x, y }`.) *>
typedef Vec2 = double[<2>];

<* Convert this point into a `Vec2`. Rust: `Point::to_vec2`. *>
fn Vec2 Point.to_vec2(self) => (Vec2)(double[<2>])self;
<* `self + v` (Rust: `impl Add<Vec2> for Point`). *>
fn Point Point.add_vec2(self, Vec2 v) => (Point)((double[<2>])self + (double[<2>])v);
<* `self - v` (Rust: `impl Sub<Vec2> for Point`). *>
fn Point Point.sub_vec2(self, Vec2 v) => (Point)((double[<2>])self - (double[<2>])v);
<* The vector from `other` to `self` (Rust: `impl Sub<Point> for Point`). *>
fn Vec2 Point.sub_point(self, Point other) => (Vec2)((double[<2>])self - (double[<2>])other);
<* Rust: `Debug for Point`: `(x, y)`. *>
fn sz? Point.to_format(&self, Formatter* f) @dynamic => f.printf("(%s, %s)", fmt_f64(self.x), fmt_f64(self.y));

<* Convert this size into a `Vec2`, with `width` mapped to `x` and `height` mapped to `y`. Rust: `Size::to_vec2`. *>
fn Vec2 Size.to_vec2(self) => (Vec2)(double[<2>])self;
<* The width (Rust: the `width` field). *>
fn double Size.width(self) => self.x;
<* The height (Rust: the `height` field). *>
fn double Size.height(self) => self.y;
<* Rust: `Debug for Size`: `(width×height)`. *>
fn sz? Size.to_format(&self, Formatter* f) @dynamic => f.printf("(%s×%s)", fmt_f64(self.x), fmt_f64(self.y));

<* Convert this vector into a `Point`. Rust: `Vec2::to_point`. *>
fn Point Vec2.to_point(self) => (Point)(double[<2>])self;
<* Convert this vector into a `Size`. Rust: `Vec2::to_size`. *>
fn Size Vec2.to_size(self) => (Size)(double[<2>])self;
<* Rust: `Debug for Vec2`: `(x, y)`. *>
fn sz? Vec2.to_format(&self, Formatter* f) @dynamic => f.printf("(%s, %s)", fmt_f64(self.x), fmt_f64(self.y));

<* Constructors of `Point`. *>
module accesskit::point;
import accesskit;
<* The point (0, 0). Rust: `Point::ZERO`. *>
const Point ZERO = { 0, 0 };
<* The point at the origin; (0, 0). Rust: `Point::ORIGIN`. *>
const Point ORIGIN = { 0, 0 };
<* Create a new `Point` with the provided `x` and `y` coordinates. Rust: `Point::new`. *>
fn Point new(double x, double y) => { x, y };

<* Constructors of `Size`. *>
module accesskit::size;
import accesskit;
<* A size with zero width or height. Rust: `Size::ZERO`. *>
const Size ZERO = { 0, 0 };
<* Create a new `Size` with the provided `width` and `height`. Rust: `Size::new`. *>
fn Size new(double width, double height) => { width, height };

<* Constructors of `Vec2`. *>
module accesskit::vec2;
import accesskit;
<* The vector (0, 0). Rust: `Vec2::ZERO`. *>
const Vec2 ZERO = { 0, 0 };
<* Create a new vector. Rust: `Vec2::new`. *>
fn Vec2 new(double x, double y) => { x, y };

module accesskit;
import std::io, std::math @norecurse, std::collections::list;

<* A rectangle. Derived from [kurbo](https://github.com/linebender/kurbo). Rust: `accesskit::Rect`. *>
struct Rect
{
	<* The minimum x coordinate (left edge). *>
	double x0;
	<* The minimum y coordinate (top edge in y-down spaces). *>
	double y0;
	<* The maximum x coordinate (right edge). *>
	double x1;
	<* The maximum y coordinate (bottom edge in y-down spaces). *>
	double y1;
}

<*
 Create a new `Rect` with the same size as `self` and a new origin. Rust: `Rect::with_origin`.
*>
fn Rect Rect.with_origin(self, Point origin) => rect::from_origin_size(origin, self.size());

<* Create a new `Rect` with the same origin as `self` and a new size. Rust: `Rect::with_size`. *>
fn Rect Rect.with_size(self, Size size) => rect::from_origin_size(self.origin(), size);

<*
 The width of the rectangle.

 Note: nothing forbids negative width.
*>
fn double Rect.width(&self) => self.x1 - self.x0;

<*
 The height of the rectangle.

 Note: nothing forbids negative height.
*>
fn double Rect.height(&self) => self.y1 - self.y0;

<* Returns the minimum value for the x-coordinate of the rectangle. *>
fn double Rect.min_x(&self) => math::min(self.x0, self.x1);
<* Returns the maximum value for the x-coordinate of the rectangle. *>
fn double Rect.max_x(&self) => math::max(self.x0, self.x1);
<* Returns the minimum value for the y-coordinate of the rectangle. *>
fn double Rect.min_y(&self) => math::min(self.y0, self.y1);
<* Returns the maximum value for the y-coordinate of the rectangle. *>
fn double Rect.max_y(&self) => math::max(self.y0, self.y1);

<*
 The origin of the rectangle.

 This is the top left corner in a y-down space and with
 non-negative width and height.
*>
fn Point Rect.origin(&self) => { self.x0, self.y0 };

<* The size of the rectangle. *>
fn Size Rect.size(&self) => { self.width(), self.height() };

<*
 Take absolute value of width and height.

 The resulting rect has the same extents as the original, but is
 guaranteed to have non-negative width and height.
*>
fn Rect Rect.abs(&self)
	=> { math::min(self.x0, self.x1), math::min(self.y0, self.y1), math::max(self.x0, self.x1), math::max(self.y0, self.y1) };

<* The area of the rectangle. *>
fn double Rect.area(&self) => self.width() * self.height();

<*
 Whether this rectangle has zero area.

 Note: a rectangle with negative area is not considered empty.
*>
fn bool Rect.is_empty(&self) => self.area() == 0.0;

<* Returns `true` if `point` lies within `self`. *>
fn bool Rect.contains(&self, Point point)
	=> point.x >= self.x0 && point.x < self.x1 && point.y >= self.y0 && point.y < self.y1;

<*
 The smallest rectangle enclosing two rectangles.

 Results are valid only if width and height are non-negative. (Rust: `Rect::union`.)
*>
fn Rect Rect.union_(&self, Rect other)
	=> { math::min(self.x0, other.x0), math::min(self.y0, other.y0), math::max(self.x1, other.x1), math::max(self.y1, other.y1) };

<*
 Compute the union with one point.

 This method includes the perimeter of zero-area rectangles.
 Thus, a succession of `union_pt` operations on a series of
 points yields their enclosing rectangle.

 Results are valid only if width and height are non-negative.
*>
fn Rect Rect.union_pt(&self, Point pt)
	=> { math::min(self.x0, pt.x), math::min(self.y0, pt.y), math::max(self.x1, pt.x), math::max(self.y1, pt.y) };

<*
 The intersection of two rectangles.

 The result is zero-area if either input has negative width or
 height. The result always has non-negative width and height.
*>
fn Rect Rect.intersect(&self, Rect other)
{
	double x0 = math::max(self.x0, other.x0);
	double y0 = math::max(self.y0, other.y0);
	double x1 = math::min(self.x1, other.x1);
	double y1 = math::min(self.y1, other.y1);
	return { x0, y0, math::max(x1, x0), math::max(y1, y0) };
}

<* `self` moved by `v` (Rust: `impl Add<Vec2> for Rect`). *>
fn Rect Rect.add_vec2(self, Vec2 v) => { self.x0 + v.x, self.y0 + v.y, self.x1 + v.x, self.y1 + v.y };
<* `self` moved by `-v` (Rust: `impl Sub<Vec2> for Rect`). *>
fn Rect Rect.sub_vec2(self, Vec2 v) => { self.x0 - v.x, self.y0 - v.y, self.x1 - v.x, self.y1 - v.y };
<* Rust: `PartialEq for Rect`. *>
fn bool Rect.eq(self, Rect other) @operator(==)
	=> self.x0 == other.x0 && self.y0 == other.y0 && self.x1 == other.x1 && self.y1 == other.y1;

<* Rust: `Debug for Rect`: `Rect { x0: 0.0, y0: 0.0, x1: 1.0, y1: 1.0 }`. *>
fn sz? Rect.to_format(&self, Formatter* f) @dynamic
	=> f.printf("Rect { x0: %s, y0: %s, x1: %s, y1: %s }", fmt_f64(self.x0), fmt_f64(self.y0), fmt_f64(self.x1), fmt_f64(self.y1));

<* Constructors of `Rect`. *>
module accesskit::rect;
import accesskit;

<* The empty rectangle at the origin. Rust: `Rect::ZERO`. *>
const Rect ZERO = { 0, 0, 0, 0 };

<* A new rectangle from minimum and maximum coordinates. Rust: `Rect::new`. *>
fn Rect new(double x0, double y0, double x1, double y1) => { x0, y0, x1, y1 };

<*
 A new rectangle from two points.

 The result will have non-negative width and height. Rust: `Rect::from_points`.
*>
fn Rect from_points(Point p0, Point p1) => ((Rect){ p0.x, p0.y, p1.x, p1.y }).abs();

<*
 A new rectangle from origin and size.

 The result will have non-negative width and height. Rust: `Rect::from_origin_size`.
*>
fn Rect from_origin_size(Point origin, Size size) => from_points(origin, origin.add_vec2(size.to_vec2()));

module accesskit;
import std::io, std::math @norecurse, std::collections::list;

<*
 A 2D affine transform. Derived from [kurbo](https://github.com/linebender/kurbo). Rust: `accesskit::Affine`
 (a tuple struct of `[f64; 6]`; here the coefficients are the field `c`).

 If the coefficients are `(a, b, c, d, e, f)`, then the resulting
 transformation represents this augmented matrix:

 ```text
 | a c e |
 | b d f |
 | 0 0 1 |
 ```
*>
struct Affine
{
	double[6] c; // the coefficients `(a, b, c, d, e, f)`
}

<* Get the coefficients of the transform. Rust: `Affine::as_coeffs`. *>
fn double[6] Affine.as_coeffs(self) => self.c;

<* Compute the determinant of this transform. *>
fn double Affine.determinant(self) => self.c[0] * self.c[3] - self.c[1] * self.c[2];

<*
 Compute the inverse transform.

 Produces NaN values when the determinant is zero.
*>
fn Affine Affine.inverse(self)
{
	double inv_det = 1.0 / self.determinant();
	return { {
		inv_det * self.c[3],
		-inv_det * self.c[1],
		-inv_det * self.c[2],
		inv_det * self.c[0],
		inv_det * (self.c[2] * self.c[5] - self.c[3] * self.c[4]),
		inv_det * (self.c[1] * self.c[4] - self.c[0] * self.c[5]),
	} };
}

<*
 Compute the bounding box of a transformed rectangle.

 Returns the minimal `Rect` that encloses the given `Rect` after affine transformation.
 If the transform is axis-aligned, then this bounding box is "tight", in other words the
 returned `Rect` is the transformed rectangle.

 The returned rectangle always has non-negative width and height.
*>
fn Rect Affine.transform_rect_bbox(self, Rect rect)
{
	Point p00 = self.mul_point({ rect.x0, rect.y0 });
	Point p01 = self.mul_point({ rect.x0, rect.y1 });
	Point p10 = self.mul_point({ rect.x1, rect.y0 });
	Point p11 = self.mul_point({ rect.x1, rect.y1 });
	return rect::from_points(p00, p01).union_(rect::from_points(p10, p11));
}

<* Is this map finite? *>
fn bool Affine.is_finite(&self)
{
	foreach (v : self.c) if (!math::is_finite(v)) return false;
	return true;
}

<* Is this map NaN? *>
fn bool Affine.is_nan(&self)
{
	foreach (v : self.c) if (math::is_nan(v)) return true;
	return false;
}

<* Transform a point (Rust: `impl Mul<Point> for Affine`). *>
fn Point Affine.mul_point(self, Point other)
	=> { self.c[0] * other.x + self.c[2] * other.y + self.c[4], self.c[1] * other.x + self.c[3] * other.y + self.c[5] };

<* Compose two transforms: `(A * B) * v == A * (B * v)` (Rust: `impl Mul for Affine`). *>
fn Affine Affine.mul(self, Affine other) @operator(*)
{
	return { {
		self.c[0] * other.c[0] + self.c[2] * other.c[1],
		self.c[1] * other.c[0] + self.c[3] * other.c[1],
		self.c[0] * other.c[2] + self.c[2] * other.c[3],
		self.c[1] * other.c[2] + self.c[3] * other.c[3],
		self.c[0] * other.c[4] + self.c[2] * other.c[5] + self.c[4],
		self.c[1] * other.c[4] + self.c[3] * other.c[5] + self.c[5],
	} };
}

<* Every coefficient times `s` (Rust: `impl Mul<Affine> for f64`). *>
fn Affine Affine.scaled_by(self, double s)
{
	Affine out = self;
	foreach (&v : out.c) *v *= s;
	return out;
}

<* Rust: `PartialEq for Affine`. *>
fn bool Affine.eq(self, Affine other) @operator(==)
{
	foreach (i, v : self.c) if (v != other.c[i]) return false;
	return true;
}

<* Rust: `Debug for Affine`: `Affine([1.0, 0.0, 0.0, 1.0, 0.0, 0.0])`. *>
fn sz? Affine.to_format(&self, Formatter* f) @dynamic
{
	sz n = f.print("Affine([")!;
	foreach (i, v : self.c) n += f.printf(i ? ", %s" : "%s", fmt_f64(v))!;
	return n + f.print("])")!;
}

<* Constructors of `Affine`. *>
module accesskit::affine;
import accesskit;

<* The identity transform. Rust: `Affine::IDENTITY`. *>
const Affine IDENTITY = { { 1.0, 0.0, 0.0, 1.0, 0.0, 0.0 } };

<*
 A transform that is flipped on the y-axis. Useful for converting between
 y-up and y-down spaces. Rust: `Affine::FLIP_Y`.
*>
const Affine FLIP_Y = { { 1.0, 0.0, 0.0, -1.0, 0.0, 0.0 } };

<* A transform that is flipped on the x-axis. Rust: `Affine::FLIP_X`. *>
const Affine FLIP_X = { { -1.0, 0.0, 0.0, 1.0, 0.0, 0.0 } };

<*
 Construct an affine transform from coefficients. See `Affine` for the convention. Rust: `Affine::new`.
*>
fn Affine new(double[6] c) => { c };

<* An affine transform representing uniform scaling. Rust: `Affine::scale`. *>
fn Affine scale(double s) => { { s, 0.0, 0.0, s, 0.0, 0.0 } };

<*
 An affine transform representing non-uniform scaling
 with different scale values for x and y. Rust: `Affine::scale_non_uniform`.
*>
fn Affine scale_non_uniform(double s_x, double s_y) => { { s_x, 0.0, 0.0, s_y, 0.0, 0.0 } };

<* An affine transform representing translation. Rust: `Affine::translate`. *>
fn Affine translate(Vec2 p) => { { 1.0, 0.0, 0.0, 1.0, p.x, p.y } };

<*
 Creates an affine transformation that takes the unit square to the given rectangle.

 Useful when you want to draw into the unit square but have your output fill any rectangle.
 In this case push the `Affine` onto the transform stack. Rust: `Affine::map_unit_square`.
*>
fn Affine map_unit_square(Rect rect) => { { rect.width(), 0.0, 0.0, rect.height(), rect.x0, rect.y0 } };

<* The identity transform (Rust: `Default for Affine`). *>
fn Affine default_() => IDENTITY;
