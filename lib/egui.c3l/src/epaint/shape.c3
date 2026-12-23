<*
 The different shapes that can be painted (Rust: `epaint::shapes`, `epaint::Shape`, `epaint::ClippedShape`).

 Memory: slices inside shapes (`PathShape.points`, `BandShape.points`, `Shape.vec`) and `Galley` pointers
 are not owned by the shape; allocate them with the frame allocator (or anything that outlives tessellation).
 Rust's `Arc<Mesh>` is a `Mesh` value and `Arc<Galley>` a `Galley*`.
*>
module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

// ---------------------------------------------------------------------------
// CircleShape

<* How to paint a circle. *>
struct CircleShape
{
	Pos2 center;
	float radius;
	Color32 fill;
	Stroke stroke;
}

<* The visual bounding rectangle (includes stroke width). *>
fn Rect CircleShape.visual_bounding_rect(&self)
{
	if (self.fill.same_as(color32::TRANSPARENT) && self.stroke.is_empty()) return rect::NOTHING;
	float side = self.radius * 2.0f + self.stroke.width;
	return rect::from_center_size(self.center, { side, side });
}

<* Constructors of `CircleShape` (Rust: `CircleShape::...`). *>
module epaint::circle_shape;
import epaint, emath, ecolor;

<* A filled circle without stroke. *>
fn CircleShape filled(Pos2 center, float radius, Color32 fill_color) => { center, radius, fill_color, epaint::STROKE_NONE };
<* The outline of a circle. *>
fn CircleShape stroke(Pos2 center, float radius, Stroke stroke) => { center, radius, color32::TRANSPARENT, stroke };

// ---------------------------------------------------------------------------
// EllipseShape

module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

<* How to paint an ellipse. *>
struct EllipseShape
{
	Pos2 center;
	<*
	 Radius is the vector (a, b) where the width of the ellipse is 2a and the height is 2b.
	*>
	Vec2 radius;
	Color32 fill;
	Stroke stroke;
	<*
	 Rotate the ellipse by this many radians clockwise around its center.
	*>
	float angle;
}

<* Set the rotation of the ellipse (in radians, clockwise). The ellipse rotates around its center. *>
fn EllipseShape EllipseShape.with_angle(self, float angle) { self.angle = angle; return self; }

<* Set the rotation of the ellipse (in radians, clockwise) around a custom pivot point. *>
fn EllipseShape EllipseShape.with_angle_and_pivot(self, float angle, Pos2 pivot)
{
	self.angle = angle;
	self.center = pivot + rot2::from_angle(angle) * (self.center - pivot);
	return self;
}

<* The visual bounding rectangle (includes stroke width). *>
fn Rect EllipseShape.visual_bounding_rect(&self)
{
	if (self.fill.same_as(color32::TRANSPARENT) && self.stroke.is_empty()) return rect::NOTHING;
	Rect r = rect::from_center_size({ 0, 0 }, self.radius * 2.0f + (Vec2){ self.stroke.width, self.stroke.width });
	return r.rotate_bb(rot2::from_angle(self.angle)).translate(self.center);
}

<* Constructors of `EllipseShape` (Rust: `EllipseShape::...`). *>
module epaint::ellipse_shape;
import epaint, emath, ecolor;

<* A filled ellipse without stroke. *>
fn EllipseShape filled(Pos2 center, Vec2 radius, Color32 fill_color) => { center, radius, fill_color, epaint::STROKE_NONE, 0 };
<* The outline of an ellipse. *>
fn EllipseShape stroke(Pos2 center, Vec2 radius, Stroke stroke) => { center, radius, color32::TRANSPARENT, stroke, 0 };

// ---------------------------------------------------------------------------
// LineSegment, PathShape

module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

<* The payload of `Shape::LineSegment { points, stroke }` (a named struct in C3). *>
struct LineSegmentShape
{
	Pos2[2] points;
	Stroke stroke;
}

<*
 A path which can be stroked and/or filled (if closed).

 If you want a path of varying width, use `BandShape` instead.
*>
struct PathShape
{
	<*
	 Filled paths should prefer clockwise order. Not owned (frame allocated).
	*>
	Pos2[] points;
	<*
	 If true, connect the first and last of the points together.
	 This is required if `fill` is not transparent.
	*>
	bool closed;
	<*
	 Fill is only supported for convex polygons.
	*>
	Color32 fill;
	<*
	 Color and thickness of the line.
	*>
	PathStroke stroke;
}

<* The visual bounding rectangle (includes stroke width). *>
fn Rect PathShape.visual_bounding_rect(&self)
{
	if (self.fill.same_as(color32::TRANSPARENT) && self.stroke.is_empty()) return rect::NOTHING;
	return rect::from_points(self.points).expand(self.stroke.width * 0.5f);
}

<* Constructors of `PathShape` (Rust: `PathShape::...`; use `path_stroke::from(stroke)` to pass a `Stroke`). *>
module epaint::path_shape;
import epaint, emath, ecolor;

<*
 A line through many points.

 Use `shape::line_segment` instead if your line only connects two points.
*>
fn PathShape line(Pos2[] points, PathStroke stroke) => { points, false, color32::TRANSPARENT, stroke };
<*
 A line that closes back to the start point again.
*>
fn PathShape closed_line(Pos2[] points, PathStroke stroke) => { points, true, color32::TRANSPARENT, stroke };
<*
 A convex polygon with a fill and optional stroke.

 The most performant winding order is clockwise.
*>
fn PathShape convex_polygon(Pos2[] points, Color32 fill, PathStroke stroke) => { points, true, fill, stroke };

// ---------------------------------------------------------------------------
// BandShape

module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

<* A sample in a `BandShape`. *>
struct BandPoint
{
	<*
	 The horizontal position of this sample.
	*>
	float x;
	<*
	 The vertical extent of the band at `x`.
	*>
	Rangef y;
}

<* Whether all coordinates are finite. *>
fn bool BandPoint.is_finite(self) => math::is_finite(self.x) && math::is_finite(self.y.min) && math::is_finite(self.y.max);
<* Finite and with `y.min <= y.max` (Rust: `pub(crate) fn is_valid`). *>
fn bool BandPoint.is_valid(self) => self.is_finite() && self.y.min <= self.y.max;
<* Equality (Rust: `PartialEq`). *>
fn bool BandPoint.eq(self, BandPoint o) @operator(==) => self.x == o.x && self.y.min == o.y.min && self.y.max == o.y.max;

<* Constructors of `BandPoint` (Rust: `BandPoint::...`). *>
module epaint::band_point;
import epaint, emath;

<* A sample at `x` spanning `y`. *>
fn BandPoint new(float x, Rangef y) => { x, y };
<* A sample centered on `pos` with the given vertical width. *>
fn BandPoint from_pos_and_width(Pos2 pos, float width)
{
	float half_width = 0.5f * width;
	return { pos.x, { pos.y - half_width, pos.y + half_width } };
}

module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

<*
 A varying-width band along a line segment.

 If you want a meandering path of fixed width, use `PathShape` instead.

 ```
              min_y
             __________
            /          \________
     ______/                    |
    |                   ________|
    |        __________/
    |_______/
            max_y


     x-----x-x---------x-x-------x
 ```
*>
struct BandShape
{
	<*
	 The samples that define the lower and upper boundaries, sorted by `BandPoint.x`. Not owned.
	*>
	BandPoint[] points;
	<*
	 The fill color of the band.
	*>
	Color32 fill;
	<*
	 An optional stroke around the band.

	 The stroke follows the whole outline, end caps included.
	*>
	Stroke stroke;
	<*
	 Whether the stroke is inside, outside, or centered on the band edge.

	 For anything but `OUTSIDE`, the stroke color replaces the fill color.
	*>
	StrokeKind stroke_kind;
	<*
	 Rotate the band by this many radians clockwise around the origin `(0, 0)`.
	*>
	float angle;
}

<* Set if the stroke is on the inside, outside, or centered on the band edge. *>
fn BandShape BandShape.with_stroke_kind(self, StrokeKind stroke_kind) { self.stroke_kind = stroke_kind; return self; }

<*
 Set the rotation of the band (in radians, clockwise) around a custom pivot point.

 The band keeps the position it already had at `pivot`, so calling this again with a different
 angle rotates around the same point. Note: the points are adjusted in place (the slice is shared).
*>
fn BandShape BandShape.with_angle_and_pivot(self, float angle, Pos2 pivot)
{
	// The points are stored pre-rotation, so undo each rotation to get the local offset:
	Vec2 translation = rot2::from_angle(-angle) * pivot - rot2::from_angle(-self.angle) * pivot;
	self.angle = angle;
	foreach (&point : self.points)
	{
		point.x += translation.x;
		point.y.min += translation.y;
		point.y.max += translation.y;
	}
	return self;
}

<* Transform the band in-place. *>
fn void BandShape.transform(&self, TSTransform transform)
{
	Vec2 translation = rot2::from_angle(-self.angle) * transform.translation;
	foreach (&point : self.points)
	{
		point.x = transform.scaling * point.x + translation.x;
		point.y.min = transform.scaling * point.y.min + translation.y;
		point.y.max = transform.scaling * point.y.max + translation.y;
	}
	self.stroke.width *= transform.scaling;
}

<* The visual bounding rectangle, including the stroke width. *>
fn Rect BandShape.visual_bounding_rect(&self)
{
	if (!math::is_finite(self.angle) || (self.fill.same_as(color32::TRANSPARENT) && self.stroke.is_empty())) return rect::NOTHING;
	Rect r = self.local_bounding_rect();
	if (r.eq(rect::NOTHING)) return rect::NOTHING;
	float stroke_width;
	switch (self.stroke_kind)
	{
		// A band too thin for an inside stroke is widened to fit it,
		// so the stroke can reach a full width past a pinch:
		case INSIDE:
		case OUTSIDE: stroke_width = self.stroke.width;
		case MIDDLE: stroke_width = self.stroke.width / 2.0f;
	}
	return r.expand(stroke_width).rotate_bb(rot2::from_angle(self.angle));
}

<* Bounding box of the valid spans, before rotation. *>
fn Rect BandShape.local_bounding_rect(&self)
{
	Rect r = rect::NOTHING;
	for (sz i = 0; i + 1 < self.points.len; i++)
	{
		BandPoint left = self.points[i];
		BandPoint right = self.points[i + 1];
		if (left.is_valid() && right.is_valid() && left.x < right.x)
		{
			r.extend_with({ left.x, left.y.min });
			r.extend_with({ left.x, left.y.max });
			r.extend_with({ right.x, right.y.min });
			r.extend_with({ right.x, right.y.max });
		}
	}
	return r;
}

<* Constructors of `BandShape` (Rust: `BandShape::...`). *>
module epaint::band_shape;
import epaint, emath, ecolor;

<* A band with fill and stroke (stroke kind `MIDDLE`, no rotation). *>
fn BandShape new(BandPoint[] points, Color32 fill, Stroke stroke) => { points, fill, stroke, MIDDLE, 0 };
<* A filled band without stroke. *>
fn BandShape filled(BandPoint[] points, Color32 fill) => new(points, fill, epaint::STROKE_NONE);
<* The outline of a band. *>
fn BandShape stroke(BandPoint[] points, Stroke stroke) => new(points, color32::TRANSPARENT, stroke);

// ---------------------------------------------------------------------------
// RectShape

module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

<* How to paint a rectangle. *>
struct RectShape
{
	Rect rect;
	<*
	 How rounded the corners of the rectangle are.

	 Use `corner_radius::ZERO` for sharp corners.

	 This is the corner radii of the rectangle.
	 If there is a stroke, then the stroke will have an inner and outer corner radius,
	 and those will depend on `StrokeKind` and the stroke width.

	 For `StrokeKind.INSIDE`, the outside of the stroke coincides with the rectangle,
	 so the rounding will in this case specify the outer corner radius.
	*>
	CornerRadius corner_radius;
	<*
	 How to fill the rectangle.
	*>
	Color32 fill;
	<*
	 The thickness and color of the outline.

	 Whether or not the stroke is inside or outside the edge of `rect`,
	 is controlled by `stroke_kind`.
	*>
	Stroke stroke;
	<*
	 Is the stroke on the inside, outside, or centered on the rectangle?

	 If you want to perfectly tile rectangles, use `StrokeKind.INSIDE`.
	*>
	StrokeKind stroke_kind;
	<*
	 Snap the rectangle to pixels?

	 Rounding produces sharper rectangles.

	 If empty, `TessellationOptions.round_rects_to_pixels` will be used.
	*>
	Maybe{bool} round_to_pixels;
	<*
	 If larger than zero, the edges of the rectangle
	 (for both fill and stroke) will be blurred.

	 This can be used to produce shadows and glow effects.

	 The blur is currently implemented using a simple linear blur in sRGBA gamma space.
	*>
	float blur_width;
	<*
	 Controls texturing, if any.

	 Since most rectangles do not have a texture, this is optional (Rust: `Option<Arc<Brush>>`).
	*>
	Maybe{Brush} brush;
	<*
	 Rotate rectangle by this many radians clockwise around its center.
	*>
	float angle;
}

<* Set if the stroke is on the inside, outside, or centered on the rectangle. *>
fn RectShape RectShape.with_stroke_kind(self, StrokeKind stroke_kind) { self.stroke_kind = stroke_kind; return self; }
<*
 Snap the rectangle to pixels?

 Rounding produces sharper rectangles.

 If never set, `TessellationOptions.round_rects_to_pixels` will be used.
*>
fn RectShape RectShape.with_round_to_pixels(self, bool round_to_pixels) { self.round_to_pixels.set(round_to_pixels); return self; }
<*
 If larger than zero, the edges of the rectangle
 (for both fill and stroke) will be blurred.

 This can be used to produce shadows and glow effects.

 The blur is currently implemented using a simple linear blur in sRGBA gamma space.
*>
fn RectShape RectShape.with_blur_width(self, float blur_width) { self.blur_width = blur_width; return self; }
<*
 Set the texture to use when painting this rectangle, if any.
*>
fn RectShape RectShape.with_texture(self, TextureId fill_texture_id, Rect uv) { self.brush.set({ fill_texture_id, uv }); return self; }
<* Set the rotation of the rectangle (in radians, clockwise). The rectangle rotates around its center. *>
fn RectShape RectShape.with_angle(self, float angle) { self.angle = angle; return self; }

<* Set the rotation of the rectangle (in radians, clockwise) around a custom pivot point. *>
fn RectShape RectShape.with_angle_and_pivot(self, float angle, Pos2 pivot)
{
	self.angle = angle;
	Pos2 center = self.rect.center();
	Pos2 new_center = pivot + rot2::from_angle(angle) * (center - pivot);
	self.rect = self.rect.translate(new_center - center);
	return self;
}

<* The visual bounding rectangle (includes stroke width). *>
fn Rect RectShape.visual_bounding_rect(&self)
{
	if (self.fill.same_as(color32::TRANSPARENT) && self.stroke.is_empty()) return rect::NOTHING;
	float expand;
	switch (self.stroke_kind)
	{
		case INSIDE: expand = 0.0f;
		case MIDDLE: expand = self.stroke.width * 0.5f;
		case OUTSIDE: expand = self.stroke.width;
	}
	Rect expanded = self.rect.expand(expand + self.blur_width * 0.5f);
	if (self.angle == 0.0f) return expanded;
	// Rotate around the rectangle's center and compute the bounding box:
	return rect::from_center_size({ 0, 0 }, expanded.size()).rotate_bb(rot2::from_angle(self.angle)).translate(self.rect.center());
}

<*
 The texture to use when painting this rectangle, if any.

 If no texture is set, this returns `TEXTURE_DEFAULT` (Rust: `TextureId::default`).
*>
fn TextureId RectShape.fill_texture_id(&self) => self.brush.has_value ? self.brush.value.fill_texture_id : TEXTURE_DEFAULT;

<* Constructors of `RectShape` (Rust: `RectShape::...`). *>
module epaint::rect_shape;
import epaint, emath, ecolor;

<* A rectangle with fill and stroke. See also `filled` and `stroke`. *>
fn RectShape new(Rect rect, CornerRadius corner_radius, Color32 fill_color, Stroke stroke, StrokeKind stroke_kind)
	=> { .rect = rect, .corner_radius = corner_radius, .fill = fill_color, .stroke = stroke, .stroke_kind = stroke_kind };
<* A filled rectangle without stroke. *>
fn RectShape filled(Rect rect, CornerRadius corner_radius, Color32 fill_color)
	=> new(rect, corner_radius, fill_color, epaint::STROKE_NONE, OUTSIDE);
<* The outline of a rectangle. *>
fn RectShape stroke(Rect rect, CornerRadius corner_radius, Stroke stroke, StrokeKind stroke_kind)
	=> new(rect, corner_radius, color32::TRANSPARENT, stroke, stroke_kind);

// ---------------------------------------------------------------------------
// TextShape

module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

<*
 How to paint some text on screen.

 This needs to be recreated if `pixels_per_point` (dpi scale) changes.
*>
struct TextShape
{
	<*
	 Where the origin of `galley` is.

	 Usually the top left corner of the first character.
	*>
	Pos2 pos;
	<*
	 The laid out text, from `FontsView::layout_job` (Rust: `Arc<Galley>`). Not owned.
	*>
	Galley* galley;
	<*
	 Add this underline to the whole text.
	 You can also set an underline when creating the galley.
	*>
	Stroke underline;
	<*
	 Any `color32::PLACEHOLDER` in the galley will be replaced by the given color.
	 Affects everything: backgrounds, glyphs, strikethrough, underline, etc.
	*>
	Color32 fallback_color;
	<*
	 If set, the text color in the galley will be ignored and replaced
	 with the given color.

	 This only affects the glyphs and will NOT replace background color nor strikethrough/underline color.
	*>
	Maybe{Color32} override_text_color;
	<*
	 The text is rendered with this opacity in gamma space.
	 Affects everything: backgrounds, glyphs, strikethrough, underline, etc.
	*>
	float opacity_factor;
	<*
	 Rotate text by this many radians clockwise.
	 The pivot is `pos` (the upper left corner of the text).
	*>
	float angle;
}

<*
 The visual bounding rectangle.

 A galley without glyphs (e.g. the empty text of a cleared `TextEdit`) has `rect::NOTHING` as mesh bounds, and so
 does its text shape (deviation: Rust rotates the infinite corners of `NOTHING`, multiplying them by zero into NaN).
*>
fn Rect TextShape.visual_bounding_rect(&self)
{
	if (self.galley.mesh_bounds.is_negative()) return rect::NOTHING;
	return self.galley.mesh_bounds.rotate_bb(rot2::from_angle(self.angle)).translate(self.pos);
}

<* Add this underline to the whole text. *>
fn TextShape TextShape.with_underline(self, Stroke underline) { self.underline = underline; return self; }
<* Use the given color for the text, regardless of what color is already in the galley. *>
fn TextShape TextShape.with_override_text_color(self, Color32 override_text_color) { self.override_text_color.set(override_text_color); return self; }
<* Set text rotation to `angle` radians clockwise. The pivot is `pos` (the upper left corner of the text). *>
fn TextShape TextShape.with_angle(self, float angle) { self.angle = angle; return self; }

<* Set the text rotation to `angle` radians clockwise. The pivot is the given `anchor` point on the text bounding box. *>
fn TextShape TextShape.with_angle_and_anchor(self, float angle, Align2 anchor)
{
	self.angle = angle;
	Vec2 a0 = anchor.pos_in_rect(&self.galley.rect);
	Vec2 a1 = rot2::from_angle(angle) * a0;
	self.pos += a0 - a1;
	return self;
}

<* Render text with this opacity in gamma space. *>
fn TextShape TextShape.with_opacity_factor(self, float opacity_factor) { self.opacity_factor = opacity_factor; return self; }

<* Constructors of `TextShape` (Rust: `TextShape::...`). *>
module epaint::text_shape;
import epaint, emath, ecolor;

<*
 The given fallback color will be used for any uncolored part of the galley (using `color32::PLACEHOLDER`).

 Any non-placeholder color in the galley takes precedence over this fallback color.
*>
fn TextShape new(Pos2 pos, Galley* galley, Color32 fallback_color)
	=> { .pos = pos, .galley = galley, .underline = epaint::STROKE_NONE, .fallback_color = fallback_color, .opacity_factor = 1.0f };

// ---------------------------------------------------------------------------
// PaintCallback

module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

<*
 Information passed along with `PaintCallback` (`ShapeKind.CALLBACK`).
*>
struct PaintCallbackInfo
{
	<*
	 Viewport in points.

	 This specifies where on the screen to paint, and the borders of this
	 Rect is the [-1, +1] of the Normalized Device Coordinates.

	 Note than only a portion of this may be visible due to `clip_rect`.

	 This comes from `PaintCallback.rect`.
	*>
	Rect viewport;
	<*
	 Clip rectangle in points.
	*>
	Rect clip_rect;
	<*
	 Pixels per point.
	*>
	float pixels_per_point;
	<*
	 Full size of the screen, in pixels.
	*>
	uint[<2>] screen_size_px;
}

<* The viewport rectangle. This is what you would use in e.g. `glViewport`. *>
fn ViewportInPixels PaintCallbackInfo.viewport_in_pixels(&self)
	=> viewport_in_pixels::from_points(&self.viewport, self.pixels_per_point, self.screen_size_px);
<* The "scissor" or "clip" rectangle. This is what you would use in e.g. `glScissor`. *>
fn ViewportInPixels PaintCallbackInfo.clip_rect_in_pixels(&self)
	=> viewport_in_pixels::from_points(&self.clip_rect, self.pixels_per_point, self.screen_size_px);

<*
 If you want to paint some 3D shapes inside an egui region, you can use this.
 This is advanced usage, and is backend specific.
*>
struct PaintCallback
{
	<*
	 Where to paint.

	 This will become `PaintCallbackInfo.viewport`.
	*>
	Rect rect;
	<*
	 Paint something custom (e.g. 3D stuff).

	 The concrete value of `callback` depends on the rendering backend used
	 (Rust: `Arc<dyn Any>`, e.g. `egui_glow::CallbackFn` or `egui_wgpu::Callback`).

	 If the type is not the one expected by the current backend the callback
	 will not be drawn.

	 The rendering backend is responsible for first setting the active viewport to
	 `rect`.

	 The rendering backend is also responsible for restoring any state, such as the bound shader
	 program, vertex array, etc.

	 The value is not owned by the shape.
	*>
	any callback;
}

<* Equality (Rust: `PartialEq`: same rect and same callback pointer). *>
fn bool PaintCallback.eq(self, PaintCallback o) @operator(==) => self.rect.eq(o.rect) && self.callback.ptr == o.callback.ptr;

// ---------------------------------------------------------------------------
// Shape

<* The variant tag of a `Shape`. *>
enum ShapeKind : char
{
	<*
	 Paint nothing. This can be useful as a placeholder.
	*>
	NOOP,
	<*
	 Recursively nest more shapes (`vec`): sometimes a convenience to be able to do.
	 For performance reasons it is better to avoid it.
	*>
	VEC,
	<*
	 Circle with optional outline and fill.
	*>
	CIRCLE,
	<*
	 Ellipse with optional outline and fill.
	*>
	ELLIPSE,
	<*
	 A line between two points.
	*>
	LINE_SEGMENT,
	<*
	 A series of lines between points.
	 The path can have a stroke and/or fill (if closed).

	 If you want a path of varying width, use `BAND` instead.
	*>
	PATH,
	<*
	 A varying-width band along a direction.

	 If you want a path of fixed width, use `PATH` instead.
	*>
	BAND,
	<*
	 Rectangle with optional outline and fill.
	*>
	RECT,
	<*
	 Text.

	 This needs to be recreated if `pixels_per_point` (dpi scale) changes.
	*>
	TEXT,
	<*
	 A general triangle mesh.

	 Can be used to display images.
	*>
	MESH,
	<*
	 A quadratic Bézier curve (https://en.wikipedia.org/wiki/B%C3%A9zier_curve).
	*>
	QUADRATIC_BEZIER,
	<*
	 A cubic Bézier curve (https://en.wikipedia.org/wiki/B%C3%A9zier_curve).
	*>
	CUBIC_BEZIER,
	<*
	 Backend-specific painting.
	*>
	CALLBACK,
	<*
	 Sets the pixels of a rect (`clear`) to transparent black, replacing whatever was painted there
	 before.

	 Shapes painted after it blend over the transparent pixels as usual. Only the part inside
	 the clip rect is cleared.
	*>
	CLEAR,
}

<*
 A paint primitive such as a circle or a piece of text (a tagged union over `kind`).
 Coordinates are all screen space points (not physical pixels).

 You should generally recreate your shapes each frame. `TEXT` depends on the current
 `pixels_per_point` (dpi scale) and must be recreated every time it changes.
*>
struct Shape
{
	ShapeKind kind;
	union
	{
		Shape[] vec;                           // VEC (not owned)
		CircleShape circle;                    // CIRCLE
		EllipseShape ellipse;                  // ELLIPSE
		LineSegmentShape line_segment;         // LINE_SEGMENT
		PathShape path;                        // PATH
		BandShape band;                        // BAND
		RectShape rect;                        // RECT
		TextShape text;                        // TEXT
		Mesh mesh;                             // MESH (Rust: `Arc<Mesh>`)
		QuadraticBezierShape quadratic_bezier; // QUADRATIC_BEZIER
		CubicBezierShape cubic_bezier;         // CUBIC_BEZIER
		PaintCallback callback;                // CALLBACK
		Rect clear;                            // CLEAR
	}
}

<* Paints nothing (Rust: `Shape::Noop`; also `shape::NOOP`). *>
const Shape SHAPE_NOOP = { .kind = NOOP };

<* The visual bounding rectangle (includes stroke widths). *>
fn Rect Shape.visual_bounding_rect(&self)
{
	switch (self.kind)
	{
		case NOOP: return rect::NOTHING;
		case VEC:
			Rect r = rect::NOTHING;
			foreach (&s : self.vec) r = r | s.visual_bounding_rect();
			return r;
		case CIRCLE: return self.circle.visual_bounding_rect();
		case ELLIPSE: return self.ellipse.visual_bounding_rect();
		case LINE_SEGMENT:
			if (self.line_segment.stroke.is_empty()) return rect::NOTHING;
			return rect::from_two_pos(self.line_segment.points[0], self.line_segment.points[1]).expand(self.line_segment.stroke.width * 0.5f);
		case PATH: return self.path.visual_bounding_rect();
		case BAND: return self.band.visual_bounding_rect();
		case RECT: return self.rect.visual_bounding_rect();
		case TEXT: return self.text.visual_bounding_rect();
		case MESH: return self.mesh.calc_bounds();
		case QUADRATIC_BEZIER: return self.quadratic_bezier.visual_bounding_rect();
		case CUBIC_BEZIER: return self.cubic_bezier.visual_bounding_rect();
		case CALLBACK: return self.callback.rect;
		case CLEAR: return self.clear;
	}
}

<* The texture this shape is painted with (`TEXTURE_DEFAULT` unless a textured mesh or rectangle). *>
fn TextureId Shape.texture_id(&self)
{
	switch (self.kind)
	{
		case MESH: return self.mesh.texture_id;
		case RECT: return self.rect.fill_texture_id();
		default: return TEXTURE_DEFAULT;
	}
}

<* Scale the shape by `factor`, in-place. A wrapper around `transform`. *>
fn void Shape.scale(&self, float factor) => self.transform(ts_transform::from_scaling(factor));
<* Move the shape by `delta`, in-place. A wrapper around `transform`. *>
fn void Shape.translate(&self, Vec2 delta) => self.transform(ts_transform::from_translation(delta));

<*
 Transform (move/scale) the shape in-place.

 If using a `PaintCallback`, note that only the rect is scaled as opposed
 to other shapes where the stroke is also scaled.
*>
fn void Shape.transform(&self, TSTransform transform)
{
	switch (self.kind)
	{
		case NOOP: break;
		case VEC: foreach (&s : self.vec) s.transform(transform);
		case CIRCLE:
			self.circle.center = transform * self.circle.center;
			self.circle.radius *= transform.scaling;
			self.circle.stroke.width *= transform.scaling;
		case ELLIPSE:
			self.ellipse.center = transform * self.ellipse.center;
			self.ellipse.radius *= transform.scaling;
			self.ellipse.stroke.width *= transform.scaling;
		case LINE_SEGMENT:
			foreach (&p : self.line_segment.points) *p = transform * *p;
			self.line_segment.stroke.width *= transform.scaling;
		case PATH:
			foreach (&p : self.path.points) *p = transform * *p;
			self.path.stroke.width *= transform.scaling;
		case BAND: self.band.transform(transform);
		case RECT:
			self.rect.rect = transform * self.rect.rect;
			self.rect.corner_radius = self.rect.corner_radius * transform.scaling;
			self.rect.stroke.width *= transform.scaling;
			self.rect.blur_width *= transform.scaling;
		case TEXT: self.text.transform(transform);
		case MESH: foreach (&v : self.mesh.vertices) v.pos = transform * v.pos;
		case QUADRATIC_BEZIER:
			foreach (&p : self.quadratic_bezier.points) *p = transform * *p;
			self.quadratic_bezier.stroke.width *= transform.scaling;
		case CUBIC_BEZIER:
			foreach (&p : self.cubic_bezier.points) *p = transform * *p;
			self.cubic_bezier.stroke.width *= transform.scaling;
		case CALLBACK: self.callback.rect = transform * self.callback.rect;
		case CLEAR: self.clear = transform * self.clear;
	}
}

// ---------------------------------------------------------------------------
// ClippedShape (Rust: lib.rs)

<*
 A `Shape` within a clip rectangle.

 Everything is using logical points.
 Build with `clipped_shape::new` (a zeroed `transform_after_tessellation` is invalid and paints nothing).
*>
struct ClippedShape
{
	<*
	 Clip / scissor rectangle.
	 Only show the part of the `Shape` that falls within this.
	*>
	Rect clip_rect;
	<*
	 The shape.
	*>
	Shape shape;
	<*
	 Applied to the tessellated result of `shape`, _after_ it has been snapped to the pixel grid.

	 `ts_transform::IDENTITY` means "no transform", which is what you want most of the
	 time.

	 Snapping in the shape's own coordinates makes the rendering converge on the untransformed
	 one, so this suits a transform that animates towards `ts_transform::IDENTITY`, such
	 as a popup scaling into place: it doesn't end with a jump of up to a pixel. The cost is
	 that the rendering is resampled, and so slightly blurrier, while the transform is not the
	 identity. For a lasting transform, such as a pan/zoom canvas, transform the shape itself.

	 Note that `clip_rect` is in the space this transform maps _to_.
	*>
	TSTransform transform_after_tessellation;
}

<*
 The effective `transform_after_tessellation`: the zero value (what a positional `{ clip_rect, shape }` leaves)
 means the identity, as it is not a valid transform (C3 only: Rust has no zero value).
*>
fn TSTransform ClippedShape.effective_transform(&self)
{
	TSTransform t = self.transform_after_tessellation;
	if (t.scaling == 0.0f && t.translation.x == 0.0f && t.translation.y == 0.0f) return ts_transform::IDENTITY;
	return t;
}

<*
 Transform (move/scale) the shape in-place.

 If using a `PaintCallback`, note that only the rect is scaled as opposed
 to other shapes where the stroke is also scaled.
*>
fn void ClippedShape.transform(&self, TSTransform transform)
{
	self.clip_rect = transform * self.clip_rect;
	TSTransform t = self.effective_transform();
	if (t.scaling == 1.0f && t.translation.x == 0.0f && t.translation.y == 0.0f)
	{
		self.shape.transform(transform);
	}
	else
	{
		// The shape is tessellated in its own coordinate space, so the new transform has to
		// apply to the finished rendering too, or the two would fight over the pixel grid.
		self.transform_after_tessellation = transform * t;
	}
}

<* A list of shapes. *>
alias ShapeList = List{Shape};
<* A list of clipped shapes. *>
alias ClippedShapeList = List{ClippedShape};

<* Constructors of `ClippedShape` (Rust: `ClippedShape::...`). *>
module epaint::clipped_shape;
import epaint, emath;

<* A shape with no `transform_after_tessellation`. *>
fn ClippedShape new(Rect clip_rect, Shape shape) => { clip_rect, shape, ts_transform::IDENTITY };

// ---------------------------------------------------------------------------
// Shape constructors

<* Constructors of `Shape`: `shape::circle_filled(..)` etc. mirror Rust's `Shape::circle_filled`. *>
module epaint::shape;
import epaint, emath, ecolor, std::collections::list, std::math @norecurse;

<* Paints nothing (Rust: `Shape::Noop`). *>
const Shape NOOP = epaint::SHAPE_NOOP;

<* Rust `Shape::Vec(shapes)` / `From<Vec<Shape>>`: nest shapes (the slice is not copied). *>
fn Shape vec(Shape[] shapes) => { .kind = VEC, .vec = shapes };
<* Rust `Shape::Clear(rect)`: set the pixels of `rect` (within the clip rect) to transparent black. *>
fn Shape clear(Rect rect) => { .kind = CLEAR, .clear = rect };

<*
 Rust `From<X> for Shape` / the variant constructors: wraps a `CircleShape`, `EllipseShape`, `PathShape`,
 `BandShape`, `RectShape`, `TextShape`, `Mesh`, `QuadraticBezierShape`, `CubicBezierShape`, `PaintCallback`
 or `Shape[]` (as `VEC`) in a `Shape`.
*>
macro Shape from(x)
{
	$switch:
		$case $Typeof(x) == CircleShape: return { .kind = CIRCLE, .circle = x };
		$case $Typeof(x) == EllipseShape: return { .kind = ELLIPSE, .ellipse = x };
		$case $Typeof(x) == PathShape: return { .kind = PATH, .path = x };
		$case $Typeof(x) == BandShape: return { .kind = BAND, .band = x };
		$case $Typeof(x) == RectShape: return { .kind = RECT, .rect = x };
		$case $Typeof(x) == TextShape: return { .kind = TEXT, .text = x };
		$case $Typeof(x) == Mesh: return { .kind = MESH, .mesh = x };
		$case $Typeof(x) == QuadraticBezierShape: return { .kind = QUADRATIC_BEZIER, .quadratic_bezier = x };
		$case $Typeof(x) == CubicBezierShape: return { .kind = CUBIC_BEZIER, .cubic_bezier = x };
		$case $Typeof(x) == PaintCallback: return { .kind = CALLBACK, .callback = x };
		$case $Typeof(x) == Shape[]: return vec(x);
		$default: $error "shape::from: unsupported type";
	$endswitch
}

<*
 A line between two points.
 More efficient than calling `line` (Rust takes `points: [Pos2; 2]`).
*>
fn Shape line_segment(Pos2 a, Pos2 b, Stroke stroke) => { .kind = LINE_SEGMENT, .line_segment = { { a, b }, stroke } };
<* A horizontal line. *>
fn Shape hline(Rangef x, float y, Stroke stroke) => line_segment({ x.min, y }, { x.max, y }, stroke);
<* A vertical line. *>
fn Shape vline(float x, Rangef y, Stroke stroke) => line_segment({ x, y.min }, { x, y.max }, stroke);

<*
 A line through many points; `points` is not copied.

 Use `line_segment` instead if your line only connects two points.
 Rust takes `impl Into<PathStroke>`: for a `PathStroke` use `shape::from(path_shape::line(points, s))`.
*>
fn Shape line(Pos2[] points, Stroke stroke) => from(path_shape::line(points, path_stroke::from_stroke(stroke)));
<* A line that closes back to the start point again; `points` is not copied. *>
fn Shape closed_line(Pos2[] points, Stroke stroke) => from(path_shape::closed_line(points, path_stroke::from_stroke(stroke)));
<*
 A convex polygon with a fill and optional stroke; `points` is not copied.

 The most performant winding order is clockwise.
*>
fn Shape convex_polygon(Pos2[] points, Color32 fill, Stroke stroke)
	=> from(path_shape::convex_polygon(points, fill, path_stroke::from_stroke(stroke)));

<* Turn a line into equally spaced dots (allocated with `allocator`). *>
fn Shape[] dotted_line(Pos2[] path, Color32 color, float spacing, float radius, Allocator allocator = tmem)
{
	ShapeList shapes;
	shapes.init(allocator);
	points_from_line(path, spacing, radius, color, &shapes);
	return shapes.array_view();
}

<* Turn a line into dashes (allocated with `allocator`). *>
fn Shape[] dashed_line(Pos2[] path, Stroke stroke, float dash_length, float gap_length, Allocator allocator = tmem)
{
	ShapeList shapes;
	shapes.init(allocator);
	dashes_from_line(path, stroke, { dash_length }, { gap_length }, &shapes, 0.0f);
	return shapes.array_view();
}

<*
 Turn a line into dashes with different dash/gap lengths and a start offset (allocated with `allocator`).
 @require dash_lengths.len == gap_lengths.len
*>
fn Shape[] dashed_line_with_offset(Pos2[] path, Stroke stroke, float[] dash_lengths, float[] gap_lengths, float dash_offset, Allocator allocator = tmem)
{
	ShapeList shapes;
	shapes.init(allocator);
	dashes_from_line(path, stroke, dash_lengths, gap_lengths, &shapes, dash_offset);
	return shapes.array_view();
}

<*
 Turn a line into dashes, appending to `shapes`. If you need to create many dashed lines use this instead of
 `dashed_line`.
*>
fn void dashed_line_many(Pos2[] points, Stroke stroke, float dash_length, float gap_length, ShapeList* shapes)
	=> dashes_from_line(points, stroke, { dash_length }, { gap_length }, shapes, 0.0f);

<*
 Turn a line into dashes with different dash/gap lengths and a start offset, appending to `shapes`. If you need to
 create many dashed lines use this instead of `dashed_line_with_offset`.

 @require dash_lengths.len == gap_lengths.len
*>
fn void dashed_line_many_with_offset(Pos2[] points, Stroke stroke, float[] dash_lengths, float[] gap_lengths, float dash_offset, ShapeList* shapes)
	=> dashes_from_line(points, stroke, dash_lengths, gap_lengths, shapes, dash_offset);

<*
 A filled triangle inscribed in `rect`, pointing down; the points are allocated with `allocator`.

 `rotation` is in radians, and rotates the triangle around the center of `rect`:
 `0.0` points down, `TAU / 4.0` left, `TAU / 2.0` up, and `-TAU / 4.0` right.

 Useful to paint small arrow icons in the ui, like the one on combo boxes or submenu buttons.
*>
fn Shape rotated_triangle(Rect rect, float rotation, Color32 fill, Allocator allocator = tmem)
{
	Rot2 rot = rot2::from_angle(rotation);
	Pos2[] points = alloc::new_array(allocator, Pos2, 3);
	points[0] = rect.left_top();
	points[1] = rect.right_top();
	points[2] = rect.center_bottom();
	foreach (&p : points) *p = rect.center() + rot * (*p - rect.center());
	return convex_polygon(points, fill, epaint::STROKE_NONE);
}

<* A filled circle. *>
fn Shape circle_filled(Pos2 center, float radius, Color32 fill_color) => from(circle_shape::filled(center, radius, fill_color));
<* The outline of a circle. *>
fn Shape circle_stroke(Pos2 center, float radius, Stroke stroke) => from(circle_shape::stroke(center, radius, stroke));
<* A filled ellipse. *>
fn Shape ellipse_filled(Pos2 center, Vec2 radius, Color32 fill_color) => from(ellipse_shape::filled(center, radius, fill_color));
<* The outline of an ellipse. *>
fn Shape ellipse_stroke(Pos2 center, Vec2 radius, Stroke stroke) => from(ellipse_shape::stroke(center, radius, stroke));
<* A filled rectangle. See also `rect_stroke`. *>
fn Shape rect_filled(Rect rect, CornerRadius corner_radius, Color32 fill_color) => from(rect_shape::filled(rect, corner_radius, fill_color));
<* The outline of a rectangle. See also `rect_filled`. *>
fn Shape rect_stroke(Rect rect, CornerRadius corner_radius, Stroke stroke, StrokeKind stroke_kind)
	=> from(rect_shape::stroke(rect, corner_radius, stroke, stroke_kind));
<* A rectangle with fill and stroke (not in Rust: `Shape::Rect(RectShape::new(..))`). *>
fn Shape rect(Rect rect, CornerRadius corner_radius, Color32 fill, Stroke stroke, StrokeKind stroke_kind = INSIDE)
	=> from(rect_shape::new(rect, corner_radius, fill, stroke, stroke_kind));

<*
 Paints a gradient rectangle that transitions from `colors[0]` to `colors[1]`
 along the given `direction`; the mesh uses `allocator`.

 For example, `TOP_DOWN` paints `colors[0]` at the top edge fading
 to `colors[1]` at the bottom edge.
*>
fn Shape gradient_rect(Rect rect, Direction direction, Color32[2] colors, Allocator allocator = tmem)
{
	Color32 c_from = colors[0];
	Color32 c_to = colors[1];
	Color32[4] c;
	switch (direction)
	{
		case TOP_DOWN: c = { c_from, c_from, c_to, c_to };
		case BOTTOM_UP: c = { c_to, c_to, c_from, c_from };
		case LEFT_TO_RIGHT: c = { c_from, c_to, c_from, c_to };
		case RIGHT_TO_LEFT: c = { c_to, c_from, c_to, c_from };
	}
	Mesh m = mesh::new(allocator);
	m.add_triangle(0, 1, 2);
	m.add_triangle(2, 1, 3);
	m.colored_vertex(rect.left_top(), c[0]);
	m.colored_vertex(rect.right_top(), c[1]);
	m.colored_vertex(rect.left_bottom(), c[2]);
	m.colored_vertex(rect.right_bottom(), c[3]);
	return from(m);
}

<* Text laid out without wrapping, placed by `anchor` relative to `pos` (the galley is allocated with `allocator`). *>
fn Shape text(Fonts* fonts, Pos2 pos, Align2 anchor, String text, FontId font_id, Color32 color, Allocator allocator = tmem)
{
	Galley* g = fonts.layout_no_wrap(allocator, text, font_id, color);
	Rect r = anchor.anchor_size(pos, g.size());
	return galley(r.min, g, color);
}

<*
 Laid out text. Any uncolored parts of the `Galley` (using `color32::PLACEHOLDER`) will be replaced with the given color.

 Any non-placeholder color in the galley takes precedence over this fallback color.
*>
fn Shape galley(Pos2 pos, Galley* galley, Color32 fallback_color) => from(text_shape::new(pos, galley, fallback_color));
<*
 All text color in the `Galley` will be replaced with the given color.
*>
fn Shape galley_with_override_text_color(Pos2 pos, Galley* galley, Color32 text_color)
	=> from(text_shape::new(pos, galley, text_color).with_override_text_color(text_color));

<* A triangle mesh (the mesh value is taken over by the shape). *>
fn Shape mesh(Mesh mesh) => from(mesh);

<*
 An image at the given position: a textured mesh allocated with `allocator`.

 `uv` should normally be `{ { 0, 0 }, { 1, 1 } }`
 unless you want to crop or flip the image.

 `tint` is a color multiplier. Use `color32::WHITE` if you don't want to tint the image.
*>
fn Shape image(TextureId texture_id, Rect rect, Rect uv, Color32 tint, Allocator allocator = tmem)
{
	Mesh m = mesh::with_texture(allocator, texture_id);
	m.add_rect_with_uv(rect, uv, tint);
	return from(m);
}

<* A custom backend paint callback covering `rect` (Rust: `Shape::Callback(PaintCallback { rect, callback })`). *>
fn Shape paint_callback(Rect rect, any callback) => from((PaintCallback){ rect, callback });

<* Creates equally spaced filled circles from a line. *>
fn void points_from_line(Pos2[] path, float spacing, float radius, Color32 color, ShapeList* shapes) @private
{
	float position_on_segment = 0.0f;
	for (sz i = 0; i + 1 < path.len; i++)
	{
		Pos2 start = path[i];
		Vec2 vector = path[i + 1] - start;
		float segment_length = vector.length();
		while (position_on_segment < segment_length)
		{
			shapes.push(circle_filled(start + vector * (position_on_segment / segment_length), radius, color));
			position_on_segment += spacing;
		}
		position_on_segment -= segment_length;
	}
}

<*
 Creates dashes from a line.
 @require dash_lengths.len == gap_lengths.len : "Mismatched dash and gap lengths"
*>
fn void dashes_from_line(Pos2[] path, Stroke stroke, float[] dash_lengths, float[] gap_lengths, ShapeList* shapes, float dash_offset) @private
{
	float position_on_segment = dash_offset;
	bool drawing_dash = false;
	sz step = 0;
	sz steps = dash_lengths.len;
	for (sz i = 0; i + 1 < path.len; i++)
	{
		Pos2 start = path[i];
		Pos2 end = path[i + 1];
		Vec2 vector = end - start;
		float segment_length = vector.length();
		Pos2 start_point = start;
		while (position_on_segment < segment_length)
		{
			Pos2 new_point = start + vector * (position_on_segment / segment_length);
			if (drawing_dash)
			{
				// This is the end point.
				shapes.push(line_segment(start_point, new_point, stroke));
				position_on_segment += gap_lengths[step];
				step++;
				if (step >= steps) step = 0;
			}
			else
			{
				// Start a new dash.
				start_point = new_point;
				position_on_segment += dash_lengths[step];
			}
			drawing_dash = !drawing_dash;
		}
		// If the segment ends and the dash is not finished, add the segment's end point.
		if (drawing_dash) shapes.push(line_segment(start_point, end, stroke));
		position_on_segment -= segment_length;
	}
}

// ---------------------------------------------------------------------------
// shape_transform

module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

<* Adjusts one color in place; `user` is the pointer given to `shape_transform::adjust_colors`. *>
alias AdjustColorFn = fn void(Color32* color, void* user);

<* Rust: `epaint::shape_transform`. *>
module epaint::shape_transform;
import epaint, emath, ecolor;

struct UvAdjust @private
{
	ColorModeUvFn inner;
	void* inner_user;
	AdjustColorFn adjust;
	void* adjust_user;
}

fn Color32 adjusted_uv(Rect bbox, Pos2 pos, void* user) @private
{
	UvAdjust* a = user;
	Color32 c = a.inner(bbox, pos, a.inner_user);
	a.adjust(&c, a.adjust_user);
	return c;
}

<* Adjust a `ColorMode`: solid colors directly, `UV` callbacks are wrapped (the wrapper is allocated with `allocator`). *>
fn void adjust_color_mode(Allocator allocator, ColorMode* color_mode, AdjustColorFn adjust_color, void* user) @private
{
	if (color_mode.kind == SOLID)
	{
		adjust_color(&color_mode.solid, user);
		return;
	}
	UvAdjust* a = alloc::new(allocator, UvAdjust);
	*a = { color_mode.uv, color_mode.uv_user, adjust_color, user };
	*color_mode = color_mode::uv(&adjusted_uv, a);
}

<*
 Call `adjust_color` on every color of `shape` (recursing into `VEC`).

 Remember to handle `color32::PLACEHOLDER` specially! Callback shapes can't be tinted.
 `user` must stay valid as long as the shape is used (UV color callbacks are wrapped and call it lazily);
 `allocator` is used for those wrappers and for the copy of a text galley whose vertex colors are adjusted.
*>
fn void adjust_colors(Shape* shape, AdjustColorFn adjust_color, void* user = null, Allocator allocator = tmem)
{
	switch (shape.kind)
	{
		case NOOP: break;
		case VEC: foreach (&s : shape.vec) adjust_colors(s, adjust_color, user, allocator);
		case LINE_SEGMENT: adjust_color(&shape.line_segment.stroke.color, user);
		case PATH:
			adjust_color(&shape.path.fill, user);
			adjust_color_mode(allocator, &shape.path.stroke.color, adjust_color, user);
		case QUADRATIC_BEZIER:
			adjust_color(&shape.quadratic_bezier.fill, user);
			adjust_color_mode(allocator, &shape.quadratic_bezier.stroke.color, adjust_color, user);
		case CUBIC_BEZIER:
			adjust_color(&shape.cubic_bezier.fill, user);
			adjust_color_mode(allocator, &shape.cubic_bezier.stroke.color, adjust_color, user);
		case BAND:
			adjust_color(&shape.band.fill, user);
			adjust_color(&shape.band.stroke.color, user);
		case CIRCLE:
			adjust_color(&shape.circle.fill, user);
			adjust_color(&shape.circle.stroke.color, user);
		case ELLIPSE:
			adjust_color(&shape.ellipse.fill, user);
			adjust_color(&shape.ellipse.stroke.color, user);
		case RECT:
			adjust_color(&shape.rect.fill, user);
			adjust_color(&shape.rect.stroke.color, user);
		case TEXT:
			TextShape* t = &shape.text;
			adjust_color(&t.underline.color, user);
			adjust_color(&t.fallback_color, user);
			if (t.override_text_color.has_value) adjust_color(&t.override_text_color.value, user);
			t.adjust_galley_colors(allocator, adjust_color, user);
		case MESH: foreach (&v : shape.mesh.vertices) adjust_color(&v.color, user);
		case CALLBACK: break; // can't tint user callback code
		case CLEAR: break;    // transparent black has no color to adjust
	}
}
