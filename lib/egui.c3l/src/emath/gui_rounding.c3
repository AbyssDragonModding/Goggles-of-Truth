<*
 Rounding of UI coordinates (Rust: `emath::GUI_ROUNDING` and the `GuiRounding` trait). The trait's methods are
 plain methods on `float`, `double`, `Vec2`/`Pos2` (one C3 type) and `Rect`.
*>
module emath;
import std::math @norecurse;

<*
 We (sometimes) round sizes and coordinates to an even multiple of this value (Rust: `GUI_ROUNDING`).

 This is only used for rounding logical UI points, used for widget coordinates and sizes.
 When rendering, you may want to round to an integer multiple of the physical pixels instead,
 using `round_to_pixels`.

 See `round_ui` for more information.

 This constant has to be a (negative) power of two so that it can be represented exactly
 by a floating point number.

 If we pick too large a value (e.g. 1 or 1/2), then we get judder during scrolling and animations.
 If we pick too small a value (e.g. 1/4096), we run the risk of rounding errors again.

 `f32` has 23 bits of mantissa, so if we use e.g. 1/8 as the rounding factor,
 we can represent all numbers up to 2^20 exactly, which is plenty
 (to my knowledge there are no displays that are a million pixels wide).
*>
const float GUI_ROUNDING = 1.0f / 32.0f;

<*
 Rounds floating point numbers to an even multiple of the GUI rounding factor, `GUI_ROUNDING`
 (Rust: `GuiRounding::round_ui`).

 Use this for widget coordinates and sizes.

 Rounding sizes and positions prevent rounding errors when doing sizing calculations.
 We don't round to integers, because that would be too coarse (causing visible juddering when scrolling,
 for instance). Instead we round to an even multiple of `GUI_ROUNDING`.
*>
fn float float.round_ui(self) => math::round(self / GUI_ROUNDING) * GUI_ROUNDING;
<* Like `round_ui`, but always rounds towards negative infinity (Rust: `GuiRounding::floor_ui`). *>
fn float float.floor_ui(self) => math::floor(self / GUI_ROUNDING) * GUI_ROUNDING;
<*
 Round a size or position to an even multiple of the physical pixel size (Rust: `GuiRounding::round_to_pixels`).

 This can be useful for crisp rendering.

 The `self` should be in coordinates of logical UI points.
 The argument `pixels_per_point` is the number of physical pixels per logical UI point.
 For instance, on a high-DPI screen, `pixels_per_point` could be `2.0`.
*>
fn float float.round_to_pixels(self, float pixels_per_point) => math::round(self * pixels_per_point) / pixels_per_point;
<*
 Will round the position to be in the center of a pixel (Rust: `GuiRounding::round_to_pixel_center`).

 The pixel size is `1.0 / pixels_per_point`.

 So if `pixels_per_point = 2` (i.e. `pixel size = 0.5`),
 then the position will be rounded to the closest of `…, 0.25, 0.75, 1.25, …`.

 This is useful, for instance, when picking the center of a line that is one pixel wide.
*>
fn float float.round_to_pixel_center(self, float pixels_per_point)
	=> (math::round(self * pixels_per_point - 0.5f) + 0.5f) / pixels_per_point;

<* Round to a multiple of `GUI_ROUNDING` (Rust: `GuiRounding::round_ui` for f64). *>
fn double double.round_ui(self) => math::round(self / (double)GUI_ROUNDING) * (double)GUI_ROUNDING;
<* Round down to a multiple of `GUI_ROUNDING` (Rust: `GuiRounding::floor_ui` for f64). *>
fn double double.floor_ui(self) => math::floor(self / (double)GUI_ROUNDING) * (double)GUI_ROUNDING;
<* Round to a whole physical pixel (Rust: `GuiRounding::round_to_pixels` for f64). *>
fn double double.round_to_pixels(self, float pixels_per_point) => math::round(self * pixels_per_point) / (double)pixels_per_point;
<* Round to the center of a physical pixel (Rust: `GuiRounding::round_to_pixel_center` for f64). *>
fn double double.round_to_pixel_center(self, float pixels_per_point)
	=> (math::round(self * pixels_per_point - 0.5) + 0.5) / (double)pixels_per_point;

<* Round both components to a multiple of `GUI_ROUNDING` (Rust: `GuiRounding::round_ui` for Vec2/Pos2). *>
fn Vec2 Vec2.round_ui(self) => math::round(self / GUI_ROUNDING) * GUI_ROUNDING;
<* Round both components down to a multiple of `GUI_ROUNDING` (Rust: `GuiRounding::floor_ui`). *>
fn Vec2 Vec2.floor_ui(self) => math::floor(self / GUI_ROUNDING) * GUI_ROUNDING;
<* Round both components to whole physical pixels (Rust: `GuiRounding::round_to_pixels`). *>
fn Vec2 Vec2.round_to_pixels(self, float pixels_per_point) => math::round(self * pixels_per_point) / pixels_per_point;
<* Round both components to pixel centers (Rust: `GuiRounding::round_to_pixel_center`). *>
fn Vec2 Vec2.round_to_pixel_center(self, float pixels_per_point)
	=> (math::round(self * pixels_per_point - 0.5f) + 0.5f) / pixels_per_point;

<*
 Rounded so that two adjacent rects that tile perfectly
 will continue to tile perfectly (Rust: `GuiRounding::round_ui` for Rect).
*>
fn Rect Rect.round_ui(&self) => { self.min.round_ui(), self.max.round_ui() };
<*
 Rounded (down) so that two adjacent rects that tile perfectly
 will continue to tile perfectly (Rust: `GuiRounding::floor_ui` for Rect).
*>
fn Rect Rect.floor_ui(&self) => { self.min.floor_ui(), self.max.floor_ui() };
<*
 Rounded to pixel centers so that two adjacent rects that tile perfectly
 will continue to tile perfectly (Rust: `GuiRounding::round_to_pixel_center` for Rect).
*>
fn Rect Rect.round_to_pixel_center(&self, float pixels_per_point)
	=> { self.min.round_to_pixel_center(pixels_per_point), self.max.round_to_pixel_center(pixels_per_point) };
