<*
 Small geometry/paint helper types: `RoundedRect`, `Shadow`, `Brush`, `Direction`, `ViewportInPixels`
 (Rust: `epaint::{rounded_rect, shadow, brush, direction, viewport}`).
*>
module epaint;
import emath, ecolor, std::math @norecurse;

// ---------------------------------------------------------------------------
// RoundedRect

<*
 A rectangle geometry with rounded corners.

 Not a painting primitive. For that, see `RectShape`.
 Rust keeps the fields private behind `rect()` / `corner_radius()`; C3 forbids a method named
 like a field, so those getters are the public fields `rect` and `corner_radius` here.
 Construct with `rounded_rect::new` (which clamps the radius) to keep the invariant.
*>
struct RoundedRect
{
	Rect rect;                      // Rust: `RoundedRect::rect()`
	CornerRadiusF32 corner_radius;  // Rust: `RoundedRect::corner_radius()`; clamped to half the size of `rect`
}

<* Split into the rectangle and the corner radius (Rust returns a tuple: `(rect, corner_radius)` are the out-parameters). *>
fn void RoundedRect.into_parts(self, Rect* rect, CornerRadiusF32* corner_radius)
{
	*rect = self.rect;
	*corner_radius = self.corner_radius;
}

<* Expand the rectangle and the corner radii by the given amount. *>
fn RoundedRect RoundedRect.expand(self, float amount)
	=> rounded_rect::new(self.rect.expand(amount), self.corner_radius + corner_radius_f32::same(amount));

<* Shrink the rectangle and the corner radii by the given amount. *>
fn RoundedRect RoundedRect.shrink(self, float amount) => self.expand(-amount);

<*
 Clamp the given position to lie within this rounded rectangle.

 Positions in the corner regions are projected onto the corner arcs.
*>
fn Pos2 RoundedRect.clamp_pos(&self, Pos2 pos)
{
	Rect rect = self.rect;
	CornerRadiusF32 cr = self.corner_radius;
	pos = rect.clamp(pos);
	float[4] radii = { cr.nw, cr.ne, cr.sw, cr.se };
	Vec2[4] dirs = { { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } };
	for (int i = 0; i < 4; i++)
	{
		float radius = radii[i];
		Vec2 dir = dirs[i];
		Pos2 arc_center = rect.center() + dir * (rect.size() / 2.0f - (Vec2){ radius, radius });
		Vec2 offset = pos - arc_center;
		if (0.0f < offset.x * dir.x && 0.0f < offset.y * dir.y && radius < offset.length())
		{
			return arc_center + offset * (radius / offset.length());
		}
	}
	return pos;
}

<* Equality (Rust: `PartialEq`). *>
fn bool RoundedRect.eq(self, RoundedRect o) @operator(==) => self.rect.eq(o.rect) && self.corner_radius == o.corner_radius;

<* Constructors of `RoundedRect` (Rust: `RoundedRect::...`). *>
module epaint::rounded_rect;
import epaint, emath;

<* The corner radius is clamped to half the size of the rectangle (Rust: `RoundedRect::new`). *>
fn RoundedRect new(Rect rect, CornerRadiusF32 corner_radius)
{
	float max_radius = 0.5f * rect.size().min_elem();
	return { rect, corner_radius.at_most(max_radius).at_least(0.0f) };
}

<* Rust `From<Rect> for RoundedRect`: sharp corners. *>
fn RoundedRect from_rect(Rect rect) => { rect, corner_radius_f32::ZERO };

// ---------------------------------------------------------------------------
// Shadow

module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

<*
 The color and fuzziness of a fuzzy shape.

 Can be used for a rectangular shadow with a soft penumbra. Very similar to a box-shadow in CSS.
*>
struct Shadow
{
	<*
	 Move the shadow by this much.

	 For instance, a value of `{ 1, 2 }` will move the shadow 1 point to the right and 2 points down,
	 causing a drop-shadow effect.
	*>
	ichar[2] offset;
	<*
	 The width of the blur, i.e. the width of the fuzzy penumbra.

	 A value of 0 means a sharp shadow.
	*>
	char blur;
	<*
	 Expand the shadow in all directions by this much.
	*>
	char spread;
	<*
	 Color of the opaque center of the shadow.
	*>
	Color32 color;
}

<* No shadow at all (Rust: `Shadow::NONE`; also `shadow::NONE`). *>
const Shadow SHADOW_NONE = {};

<*
 The shape of this shadow. The `rect` argument is the rectangle of the shadow caster.
*>
fn RectShape Shadow.as_shape(&self, Rect rect, CornerRadius corner_radius)
{
	RoundedRect rr = rounded_rect::new(rect.translate({ self.offset[0], self.offset[1] }), corner_radius_f32::from_u8s(corner_radius))
		.expand((float)self.spread);
	return rect_shape::filled(rr.rect, corner_radius::from_f32s(rr.corner_radius), self.color).with_blur_width((float)self.blur);
}

<* How much larger than the parent rect are we in each direction? *>
fn MarginF32 Shadow.margin(&self)
{
	float spread = self.spread;
	float blur = self.blur;
	float ox = self.offset[0];
	float oy = self.offset[1];
	return { spread + 0.5f * blur - ox, spread + 0.5f * blur + ox, spread + 0.5f * blur - oy, spread + 0.5f * blur + oy };
}

<* The area the shadow of `r` can cover (`r` grown by `margin()`; not in Rust). *>
fn Rect Shadow.visual_bounding_rect(&self, Rect r) => r + self.margin();

<* Equality (Rust: `PartialEq`). *>
fn bool Shadow.eq(self, Shadow o) @operator(==)
	=> self.offset[0] == o.offset[0] && self.offset[1] == o.offset[1] && self.blur == o.blur && self.spread == o.spread && self.color.same_as(o.color);

<* Constants of `Shadow` (Rust: `Shadow::...`). *>
module epaint::shadow;
import epaint;

<* No shadow at all (Rust: `Shadow::NONE`). *>
const Shadow NONE = epaint::SHADOW_NONE;

// ---------------------------------------------------------------------------
// Brush, Direction, ViewportInPixels

module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

<*
 Controls texturing of a `RectShape`.
*>
struct Brush
{
	<*
	 If the rect should be filled with a texture, which one?

	 The texture is multiplied with `RectShape.fill`.
	*>
	TextureId fill_texture_id;
	<*
	 What UV coordinates to use for the texture?

	 To display a texture, set `fill_texture_id`,
	 and set this to `{ { 0, 0 }, { 1, 1 } }`.

	 Use `rect::ZERO` to turn off texturing.
	*>
	Rect uv;
}

<* Equality (Rust: `PartialEq`). *>
fn bool Brush.eq(self, Brush o) @operator(==) => self.fill_texture_id.eq(o.fill_texture_id) && self.uv.eq(o.uv);

<*
 A cardinal direction, one of `LEFT_TO_RIGHT`, `RIGHT_TO_LEFT`, `TOP_DOWN`, `BOTTOM_UP`.
*>
enum Direction : char
{
	LEFT_TO_RIGHT,
	RIGHT_TO_LEFT,
	TOP_DOWN,
	BOTTOM_UP,
}

<* True for `LEFT_TO_RIGHT` and `RIGHT_TO_LEFT`. *>
fn bool Direction.is_horizontal(self) => self == LEFT_TO_RIGHT || self == RIGHT_TO_LEFT;
<* True for `TOP_DOWN` and `BOTTOM_UP`. *>
fn bool Direction.is_vertical(self) => self == TOP_DOWN || self == BOTTOM_UP;

<* Size of the viewport in whole, physical pixels. *>
struct ViewportInPixels
{
	<*
	 Physical pixel offset for left side of the viewport.
	*>
	int left_px;
	<*
	 Physical pixel offset for top side of the viewport.
	*>
	int top_px;
	<*
	 Physical pixel offset for bottom side of the viewport.

	 This is what `glViewport`, `glScissor` etc expects for the y axis.
	*>
	int from_bottom_px;
	<*
	 Viewport width in physical pixels.
	*>
	int width_px;
	<*
	 Viewport height in physical pixels.
	*>
	int height_px;
}

<* Constructors of `ViewportInPixels` (Rust: `ViewportInPixels::...`). *>
module epaint::viewport_in_pixels;
import epaint, emath, std::math @norecurse;

<* Convert from ui points, rounding and clamping to the screen (Rust: `ViewportInPixels::from_points`). *>
fn ViewportInPixels from_points(Rect* rect, float pixels_per_point, uint[<2>] screen_size_px)
{
	int left_px = (int)math::round(pixels_per_point * rect.min.x);   // inclusive
	int top_px = (int)math::round(pixels_per_point * rect.min.y);    // inclusive
	int right_px = (int)math::round(pixels_per_point * rect.max.x);  // exclusive
	int bottom_px = (int)math::round(pixels_per_point * rect.max.y); // exclusive
	int screen_width = (int)screen_size_px[0];
	int screen_height = (int)screen_size_px[1];
	left_px = math::clamp(left_px, 0, screen_width);
	right_px = math::clamp(right_px, left_px, screen_width);
	top_px = math::clamp(top_px, 0, screen_height);
	bottom_px = math::clamp(bottom_px, top_px, screen_height);
	int width_px = right_px - left_px;
	int height_px = bottom_px - top_px;
	return { left_px, top_px, screen_height - height_px - top_px, width_px, height_px };
}
