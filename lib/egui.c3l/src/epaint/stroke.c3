<* Strokes and path coloring (Rust: `epaint::stroke` and `epaint::color`). *>
module epaint;
import emath, ecolor, std::math @norecurse;

// ---------------------------------------------------------------------------
// Stroke

<*
 Describes the width and color of a line.

 The default (zero) stroke is the same as `stroke::NONE`.
*>
struct Stroke
{
	float width;
	Color32 color;
}

<*
 No line at all; same as the default (zero) `Stroke` (Rust: `Stroke::NONE`; also `stroke::NONE`).
*>
const Stroke STROKE_NONE = { 0, { 0, 0, 0, 0 } };

<* True if width is zero or color is transparent. *>
fn bool Stroke.is_empty(self) => self.width <= 0.0f || self.color.same_as(color32::TRANSPARENT);

<* Equality (Rust: `PartialEq`). *>
fn bool Stroke.eq(self, Stroke other) @operator(==) => self.width == other.width && self.color.same_as(other.color);

<*
 Interpolate the width (linearly) and the color (in gamma space) towards `other`.

 `t = 0` gives `self`, and `t = 1` gives `other`.
*>
fn Stroke Stroke.lerp(self, Stroke other, float t)
	=> { self.width + (other.width - self.width) * t, self.color.lerp_to_gamma(other.color, t) };

<*
 For vertical or horizontal lines:
 round the stroke center to produce a sharp, pixel-aligned line.

 Odd pixel widths are centered on a pixel center, even widths between two pixels;
 strokes thinner than a pixel are centered on a pixel center too.
*>
fn void Stroke.round_center_to_pixel(self, float pixels_per_point, float* coord)
{
	float pixel_size = 1.0f / pixels_per_point;
	if (self.width <= pixel_size || is_nearest_integer_odd(pixels_per_point * self.width))
	{
		*coord = (*coord).round_to_pixel_center(pixels_per_point);
	}
	else
	{
		*coord = (*coord).round_to_pixels(pixels_per_point);
	}
}

<* Round `rect` to the pixel grid, putting odd-width strokes in the center of pixels (Rust: `pub(crate) fn round_rect_to_pixel`). *>
fn void Stroke.round_rect_to_pixel(self, float pixels_per_point, Rect* rect)
{
	float pixel_size = 1.0f / pixels_per_point;
	float width = self.width;
	if (width <= 0.0f)
	{
		*rect = rect.round_to_pixels(pixels_per_point);
	}
	else if (width <= pixel_size || is_nearest_integer_odd(pixels_per_point * width))
	{
		*rect = rect.round_to_pixel_center(pixels_per_point);
	}
	else
	{
		*rect = rect.round_to_pixels(pixels_per_point);
	}
}

<* Returns true if the nearest integer is odd. *>
fn bool is_nearest_integer_odd(float x) @private
{
	float v = x * 0.5f + 0.25f;
	return v - math::trunc(v) > 0.5f;
}

<* Describes how the stroke of a shape should be painted (Rust: `StrokeKind`). *>
enum StrokeKind : char
{
	<*
	 The stroke should be painted entirely inside of the shape.
	*>
	INSIDE,
	<*
	 The stroke should be painted right on the edge of the shape, half inside and half outside.
	*>
	MIDDLE,
	<*
	 The stroke should be painted entirely outside of the shape.
	*>
	OUTSIDE,
}

// ---------------------------------------------------------------------------
// ColorMode (Rust: `epaint::color::ColorMode`)

<*
 Callback of `ColorMode::UV`: maps the path's bounding box and a position to a color.
 `user` is the pointer given together with the callback.
*>
alias ColorModeUvFn = fn Color32(Rect bbox, Pos2 pos, void* user);

<* The variant tag of a `ColorMode`. *>
enum ColorModeKind : char
{
	<*
	 The entire path is one solid color, this is the default (Rust: `ColorMode::Solid`).
	*>
	SOLID,
	<*
	 Provide a callback which takes in the path's bounding box and a position and converts it to a color
	 (Rust: `ColorMode::UV`). When used with a path, the bounding box will have a margin of
	 `TessellationOptions.feathering_size_in_pixels`.
	*>
	UV,
}

<*
 How paths will be colored (Rust: `ColorMode`).

 `SOLID`: the entire path is one solid color (`solid`), this is the default.
 `UV`: a callback (`uv`, called with `uv_user`) takes in the path's bounding box and a position and converts it to a color.
 When used with a path, the bounding box will have a margin of `TessellationOptions.feathering_size_in_pixels`.
*>
struct ColorMode
{
	ColorModeKind kind;
	<*
	 The color of `SOLID`.
	*>
	Color32 solid;
	<*
	 The callback of `UV`.
	*>
	ColorModeUvFn uv;
	<*
	 User pointer passed to `uv`.
	*>
	void* uv_user;
}

<* Equality (Rust: `PartialEq`): two `UV` modes are never equal. *>
fn bool ColorMode.eq(self, ColorMode other) @operator(==)
	=> self.kind == SOLID && other.kind == SOLID && self.solid.same_as(other.solid);

<* The color at `pos`, given the bounding box of the path (`SOLID` ignores both). *>
fn Color32 ColorMode.color_at(self, Rect bbox, Pos2 pos) => self.kind == SOLID ? self.solid : self.uv(bbox, pos, self.uv_user);

<* Constructors of `ColorMode` (Rust: `ColorMode::...`). *>
module epaint::color_mode;
import epaint, emath, ecolor;

<* Transparent solid color (Rust: `ColorMode::TRANSPARENT`, also the `Default`). *>
const ColorMode TRANSPARENT = { .kind = SOLID };

<* One solid color (Rust: `ColorMode::Solid(color)`). *>
fn ColorMode solid(Color32 color) => { .kind = SOLID, .solid = color };

<* Color from a callback (Rust: `ColorMode::UV(callback)`). *>
fn ColorMode uv(ColorModeUvFn callback, void* user = null) => { .kind = UV, .uv = callback, .uv_user = user };

// ---------------------------------------------------------------------------
// PathStroke

module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

<*
 Describes the width and color of paths. The color can either be solid or provided by a callback.
 For more information, see `ColorMode`.

 The default (zero) stroke is the same as `path_stroke::NONE`.
*>
struct PathStroke
{
	float width;
	ColorMode color;
	StrokeKind kind;
}

<*
 No stroke (Rust: `PathStroke::NONE`; also `path_stroke::NONE`).
*>
const PathStroke PATH_STROKE_NONE = { 0, { .kind = SOLID }, MIDDLE };

<* A copy with the given kind. *>
fn PathStroke PathStroke.with_kind(self, StrokeKind kind) { self.kind = kind; return self; }
<* Set the stroke to be painted right on the edge of the shape, half inside and half outside. *>
fn PathStroke PathStroke.middle(self) { self.kind = MIDDLE; return self; }
<* Set the stroke to be painted entirely outside of the shape. *>
fn PathStroke PathStroke.outside(self) { self.kind = OUTSIDE; return self; }
<* Set the stroke to be painted entirely inside of the shape. *>
fn PathStroke PathStroke.inside(self) { self.kind = INSIDE; return self; }
<* True if width is zero or color is solid and transparent. *>
fn bool PathStroke.is_empty(self) => self.width <= 0.0f || self.color == color_mode::TRANSPARENT;
<* Equality (Rust: `PartialEq`). *>
fn bool PathStroke.eq(self, PathStroke other) @operator(==)
	=> self.width == other.width && self.color == other.color && self.kind == other.kind;

<* Constructors of `PathStroke` (Rust: `PathStroke::...`). *>
module epaint::path_stroke;
import epaint, emath, ecolor;

<* No stroke (Rust: `PathStroke::NONE`). *>
const PathStroke NONE = epaint::PATH_STROKE_NONE;

<* A solid stroke (Rust: `PathStroke::new`). *>
fn PathStroke new(float width, Color32 color) => { width, color_mode::solid(color), MIDDLE };

<*
 A stroke colored by a callback (Rust: `PathStroke::new_uv`).

 The bounding box passed to the callback will have a margin of `TessellationOptions.feathering_size_in_pixels`.
*>
fn PathStroke new_uv(float width, ColorModeUvFn callback, void* user = null) => { width, color_mode::uv(callback, user), MIDDLE };

<* Rust: `From<Stroke> for PathStroke`: an empty stroke becomes `NONE` (important, since the stroke color is used when feathering the fill). *>
fn PathStroke from_stroke(Stroke s) => s.is_empty() ? NONE : { s.width, color_mode::solid(s.color), MIDDLE };

<* Rust `impl Into<PathStroke>`: accepts a `Stroke` or a `PathStroke`. *>
macro PathStroke from(s)
{
	$if $Typeof(s) == PathStroke:
		return s;
	$else
		return from_stroke(s);
	$endif
}

<* Constructors of `Stroke` (Rust: `Stroke::...`). *>
module epaint::stroke;
import epaint, emath, ecolor;

<* No line at all (Rust: `Stroke::NONE`). *>
const Stroke NONE = epaint::STROKE_NONE;

<* A line of the given width and color (Rust: `Stroke::new`). *>
fn Stroke new(float width, Color32 color) => { width, color };
