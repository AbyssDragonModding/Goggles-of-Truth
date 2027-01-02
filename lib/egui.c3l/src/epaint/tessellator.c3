<*
 Converts graphics primitives into textured triangles (Rust: `epaint::tessellator`).

 This module converts lines, circles, text and more represented by `Shape` into textured triangles
 represented by `Mesh`, with "feathering" anti-aliasing: every edge gets a band about one physical
 pixel wide that fades to transparent.
*>
module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

<* Unit circle, 8 segments (first point repeated at the end). *>
const Vec2[9] CIRCLE_8 = {
	{ 1.000000f, 0.000000f }, { 0.707107f, 0.707107f }, { 0.000000f, 1.000000f }, { -0.707107f, 0.707107f },
	{ -1.000000f, 0.000000f }, { -0.707107f, -0.707107f }, { 0.000000f, -1.000000f }, { 0.707107f, -0.707107f },
	{ 1.000000f, 0.000000f }
};
<* Unit circle, 16 segments (first point repeated at the end). *>
const Vec2[17] CIRCLE_16 = {
	{ 1.000000f, 0.000000f }, { 0.923880f, 0.382683f }, { 0.707107f, 0.707107f }, { 0.382683f, 0.923880f },
	{ 0.000000f, 1.000000f }, { -0.382684f, 0.923880f }, { -0.707107f, 0.707107f }, { -0.923880f, 0.382683f },
	{ -1.000000f, 0.000000f }, { -0.923880f, -0.382683f }, { -0.707107f, -0.707107f }, { -0.382684f, -0.923880f },
	{ 0.000000f, -1.000000f }, { 0.382684f, -0.923879f }, { 0.707107f, -0.707107f }, { 0.923880f, -0.382683f },
	{ 1.000000f, 0.000000f }
};
<* Unit circle, 32 segments (first point repeated at the end). *>
const Vec2[33] CIRCLE_32 = {
	{ 1.000000f, 0.000000f }, { 0.980785f, 0.195090f }, { 0.923880f, 0.382683f }, { 0.831470f, 0.555570f },
	{ 0.707107f, 0.707107f }, { 0.555570f, 0.831470f }, { 0.382683f, 0.923880f }, { 0.195090f, 0.980785f },
	{ 0.000000f, 1.000000f }, { -0.195090f, 0.980785f }, { -0.382683f, 0.923880f }, { -0.555570f, 0.831470f },
	{ -0.707107f, 0.707107f }, { -0.831470f, 0.555570f }, { -0.923880f, 0.382683f }, { -0.980785f, 0.195090f },
	{ -1.000000f, 0.000000f }, { -0.980785f, -0.195090f }, { -0.923880f, -0.382683f }, { -0.831470f, -0.555570f },
	{ -0.707107f, -0.707107f }, { -0.555570f, -0.831470f }, { -0.382683f, -0.923880f }, { -0.195090f, -0.980785f },
	{ -0.000000f, -1.000000f }, { 0.195090f, -0.980785f }, { 0.382683f, -0.923880f }, { 0.555570f, -0.831470f },
	{ 0.707107f, -0.707107f }, { 0.831470f, -0.555570f }, { 0.923880f, -0.382683f }, { 0.980785f, -0.195090f },
	{ 1.000000f, -0.000000f }
};
<* Unit circle, 64 segments (first point repeated at the end). *>
const Vec2[65] CIRCLE_64 = {
	{ 1.000000f, 0.000000f }, { 0.995185f, 0.098017f }, { 0.980785f, 0.195090f }, { 0.956940f, 0.290285f },
	{ 0.923880f, 0.382683f }, { 0.881921f, 0.471397f }, { 0.831470f, 0.555570f }, { 0.773010f, 0.634393f },
	{ 0.707107f, 0.707107f }, { 0.634393f, 0.773010f }, { 0.555570f, 0.831470f }, { 0.471397f, 0.881921f },
	{ 0.382683f, 0.923880f }, { 0.290285f, 0.956940f }, { 0.195090f, 0.980785f }, { 0.098017f, 0.995185f },
	{ 0.000000f, 1.000000f }, { -0.098017f, 0.995185f }, { -0.195090f, 0.980785f }, { -0.290285f, 0.956940f },
	{ -0.382683f, 0.923880f }, { -0.471397f, 0.881921f }, { -0.555570f, 0.831470f }, { -0.634393f, 0.773010f },
	{ -0.707107f, 0.707107f }, { -0.773010f, 0.634393f }, { -0.831470f, 0.555570f }, { -0.881921f, 0.471397f },
	{ -0.923880f, 0.382683f }, { -0.956940f, 0.290285f }, { -0.980785f, 0.195090f }, { -0.995185f, 0.098017f },
	{ -1.000000f, 0.000000f }, { -0.995185f, -0.098017f }, { -0.980785f, -0.195090f }, { -0.956940f, -0.290285f },
	{ -0.923880f, -0.382683f }, { -0.881921f, -0.471397f }, { -0.831470f, -0.555570f }, { -0.773010f, -0.634393f },
	{ -0.707107f, -0.707107f }, { -0.634393f, -0.773010f }, { -0.555570f, -0.831470f }, { -0.471397f, -0.881921f },
	{ -0.382683f, -0.923880f }, { -0.290285f, -0.956940f }, { -0.195090f, -0.980785f }, { -0.098017f, -0.995185f },
	{ -0.000000f, -1.000000f }, { 0.098017f, -0.995185f }, { 0.195090f, -0.980785f }, { 0.290285f, -0.956940f },
	{ 0.382683f, -0.923880f }, { 0.471397f, -0.881921f }, { 0.555570f, -0.831470f }, { 0.634393f, -0.773010f },
	{ 0.707107f, -0.707107f }, { 0.773010f, -0.634393f }, { 0.831470f, -0.555570f }, { 0.881921f, -0.471397f },
	{ 0.923880f, -0.382683f }, { 0.956940f, -0.290285f }, { 0.980785f, -0.195090f }, { 0.995185f, -0.098017f },
	{ 1.000000f, -0.000000f }
};
<* Unit circle, 128 segments (first point repeated at the end). *>
const Vec2[129] CIRCLE_128 = {
	{ 1.000000f, 0.000000f }, { 0.998795f, 0.049068f }, { 0.995185f, 0.098017f }, { 0.989177f, 0.146730f },
	{ 0.980785f, 0.195090f }, { 0.970031f, 0.242980f }, { 0.956940f, 0.290285f }, { 0.941544f, 0.336890f },
	{ 0.923880f, 0.382683f }, { 0.903989f, 0.427555f }, { 0.881921f, 0.471397f }, { 0.857729f, 0.514103f },
	{ 0.831470f, 0.555570f }, { 0.803208f, 0.595699f }, { 0.773010f, 0.634393f }, { 0.740951f, 0.671559f },
	{ 0.707107f, 0.707107f }, { 0.671559f, 0.740951f }, { 0.634393f, 0.773010f }, { 0.595699f, 0.803208f },
	{ 0.555570f, 0.831470f }, { 0.514103f, 0.857729f }, { 0.471397f, 0.881921f }, { 0.427555f, 0.903989f },
	{ 0.382683f, 0.923880f }, { 0.336890f, 0.941544f }, { 0.290285f, 0.956940f }, { 0.242980f, 0.970031f },
	{ 0.195090f, 0.980785f }, { 0.146730f, 0.989177f }, { 0.098017f, 0.995185f }, { 0.049068f, 0.998795f },
	{ 0.000000f, 1.000000f }, { -0.049068f, 0.998795f }, { -0.098017f, 0.995185f }, { -0.146730f, 0.989177f },
	{ -0.195090f, 0.980785f }, { -0.242980f, 0.970031f }, { -0.290285f, 0.956940f }, { -0.336890f, 0.941544f },
	{ -0.382683f, 0.923880f }, { -0.427555f, 0.903989f }, { -0.471397f, 0.881921f }, { -0.514103f, 0.857729f },
	{ -0.555570f, 0.831470f }, { -0.595699f, 0.803208f }, { -0.634393f, 0.773010f }, { -0.671559f, 0.740951f },
	{ -0.707107f, 0.707107f }, { -0.740951f, 0.671559f }, { -0.773010f, 0.634393f }, { -0.803208f, 0.595699f },
	{ -0.831470f, 0.555570f }, { -0.857729f, 0.514103f }, { -0.881921f, 0.471397f }, { -0.903989f, 0.427555f },
	{ -0.923880f, 0.382683f }, { -0.941544f, 0.336890f }, { -0.956940f, 0.290285f }, { -0.970031f, 0.242980f },
	{ -0.980785f, 0.195090f }, { -0.989177f, 0.146730f }, { -0.995185f, 0.098017f }, { -0.998795f, 0.049068f },
	{ -1.000000f, 0.000000f }, { -0.998795f, -0.049068f }, { -0.995185f, -0.098017f }, { -0.989177f, -0.146730f },
	{ -0.980785f, -0.195090f }, { -0.970031f, -0.242980f }, { -0.956940f, -0.290285f }, { -0.941544f, -0.336890f },
	{ -0.923880f, -0.382683f }, { -0.903989f, -0.427555f }, { -0.881921f, -0.471397f }, { -0.857729f, -0.514103f },
	{ -0.831470f, -0.555570f }, { -0.803208f, -0.595699f }, { -0.773010f, -0.634393f }, { -0.740951f, -0.671559f },
	{ -0.707107f, -0.707107f }, { -0.671559f, -0.740951f }, { -0.634393f, -0.773010f }, { -0.595699f, -0.803208f },
	{ -0.555570f, -0.831470f }, { -0.514103f, -0.857729f }, { -0.471397f, -0.881921f }, { -0.427555f, -0.903989f },
	{ -0.382683f, -0.923880f }, { -0.336890f, -0.941544f }, { -0.290285f, -0.956940f }, { -0.242980f, -0.970031f },
	{ -0.195090f, -0.980785f }, { -0.146730f, -0.989177f }, { -0.098017f, -0.995185f }, { -0.049068f, -0.998795f },
	{ -0.000000f, -1.000000f }, { 0.049068f, -0.998795f }, { 0.098017f, -0.995185f }, { 0.146730f, -0.989177f },
	{ 0.195090f, -0.980785f }, { 0.242980f, -0.970031f }, { 0.290285f, -0.956940f }, { 0.336890f, -0.941544f },
	{ 0.382683f, -0.923880f }, { 0.427555f, -0.903989f }, { 0.471397f, -0.881921f }, { 0.514103f, -0.857729f },
	{ 0.555570f, -0.831470f }, { 0.595699f, -0.803208f }, { 0.634393f, -0.773010f }, { 0.671559f, -0.740951f },
	{ 0.707107f, -0.707107f }, { 0.740951f, -0.671559f }, { 0.773010f, -0.634393f }, { 0.803208f, -0.595699f },
	{ 0.831470f, -0.555570f }, { 0.857729f, -0.514103f }, { 0.881921f, -0.471397f }, { 0.903989f, -0.427555f },
	{ 0.923880f, -0.382683f }, { 0.941544f, -0.336890f }, { 0.956940f, -0.290285f }, { 0.970031f, -0.242980f },
	{ 0.980785f, -0.195090f }, { 0.989177f, -0.146730f }, { 0.995185f, -0.098017f }, { 0.998795f, -0.049068f },
	{ 1.000000f, -0.000000f }
};

// ---------------------------------------------------------------------------
// Path

<* A point of a `Path` (Rust: private `PathPoint`). *>
struct PathPoint
{
	Pos2 pos;
	<*
	 For filled paths the normal is used for anti-aliasing (both strokes and filled areas).

	 For strokes the normal is also used for giving thickness to the path
	 (i.e. in what direction to expand).

	 The normal could be estimated by differences between successive points,
	 but that would be less accurate (and in some cases slower).

	 Normals are normally unit-length.
	*>
	Vec2 normal;
}

<*
 A connected line (without thickness or gaps) which can be tessellated to either a stroke (with thickness)
 or a filled convex area. Used as a scratch-pad during tessellation.
 Rust: `Path(Vec<PathPoint>)`; the zero value is an empty path on the heap, or `points.init(allocator)` first.
*>
struct Path
{
	List{PathPoint} points;
}

<* Remove all points. *>
fn void Path.clear(&self) @inline => self.points.clear();
<* Reserve room for `additional` more points. *>
fn void Path.reserve(&self, sz additional) @inline => self.points.reserve(additional);
<* Append a point with its normal. *>
fn void Path.add_point(&self, Pos2 pos, Vec2 normal) @inline => self.points.push({ pos, normal });

<* Add a closed circle (the first point repeated at the end), with the vertex count chosen from the radius. *>
fn void Path.add_circle(&self, Pos2 center, float radius)
{
	// These cutoffs are based on a high-dpi display; same cutoffs as in `path::add_circle_quadrant`.
	Vec2[] circle;
	if (radius <= 2.0f)
	{
		circle = &CIRCLE_8;
	}
	else if (radius <= 5.0f)
	{
		circle = &CIRCLE_16;
	}
	else if (radius < 18.0f)
	{
		circle = &CIRCLE_32;
	}
	else if (radius < 50.0f)
	{
		circle = &CIRCLE_64;
	}
	else
	{
		circle = &CIRCLE_128;
	}
	self.reserve(circle.len);
	foreach (n : circle) self.add_point(center + n * radius, n);
}

<* Add a single straight line. *>
fn void Path.add_line_segment(&self, Pos2[2] points)
{
	self.reserve(2);
	Vec2 normal = (points[1] - points[0]).normalized().rot90();
	self.add_point(points[0], normal);
	self.add_point(points[1], normal);
}

<*
 Add an open line through the points, with miter joins (sharp corners are cut off).
 @require points.len >= 2 : "A path needs at least two points"
*>
fn void Path.add_open_points(&self, Pos2[] points)
{
	sz n = points.len;
	if (n == 2)
	{
		// Common case optimization:
		self.add_line_segment({ points[0], points[1] });
		return;
	}
	self.reserve(n);
	self.add_point(points[0], (points[1] - points[0]).normalized().rot90());
	Vec2 n0 = (points[1] - points[0]).normalized().rot90();
	for (sz i = 1; i < n - 1; i++)
	{
		Vec2 n1 = (points[i + 1] - points[i]).normalized().rot90();
		// Handle duplicated points (but not triplicated…):
		if (n0.eq({ 0, 0 }))
		{
			n0 = n1;
		}
		else if (n1.eq({ 0, 0 }))
		{
			n1 = n0;
		}
		Vec2 normal = (n0 + n1) * 0.5f;
		float length_sq = normal.length_sq();
		const float RIGHT_ANGLE_LENGTH_SQ = 0.5f;
		if (length_sq < RIGHT_ANGLE_LENGTH_SQ)
		{
			// Sharper than a right angle: cut off the sharp corner.
			Vec2 center_normal = normal.normalized();
			Vec2 n0c = (n0 + center_normal) * 0.5f;
			Vec2 n1c = (n1 + center_normal) * 0.5f;
			self.add_point(points[i], n0c / n0c.length_sq());
			self.add_point(points[i], n1c / n1c.length_sq());
		}
		else
		{
			// miter join
			self.add_point(points[i], normal / length_sq);
		}
		n0 = n1;
	}
	self.add_point(points[n - 1], (points[n - 1] - points[n - 2]).normalized().rot90());
}

<*
 Add a closed loop through the points, with miter joins (one point per input point).
 @require points.len >= 2 : "A path needs at least two points"
*>
fn void Path.add_line_loop(&self, Pos2[] points)
{
	sz n = points.len;
	self.reserve(n);
	Vec2 n0 = (points[0] - points[n - 1]).normalized().rot90();
	for (sz i = 0; i < n; i++)
	{
		sz next_i = i + 1 == n ? 0 : i + 1;
		Vec2 n1 = (points[next_i] - points[i]).normalized().rot90();
		// Handle duplicated points (but not triplicated…):
		if (n0.eq({ 0, 0 }))
		{
			n0 = n1;
		}
		else if (n1.eq({ 0, 0 }))
		{
			n1 = n0;
		}
		Vec2 normal = (n0 + n1) * 0.5f;
		float length_sq = normal.length_sq();
		// Sharp corners are not cut off for filled shapes: the feathering would make the
		// inner points cross each other (see https://github.com/emilk/egui/issues/1226).
		// miter join:
		self.add_point(points[i], normal / length_sq);
		n0 = n1;
	}
}

<*
 Fill and stroke the path, taken to be closed (i.e. returning to the start again).
 Calling this may reverse the points if they are in the wrong winding order. The preferred order is clockwise.
*>
fn void Path.fill_and_stroke(&self, float feathering, Color32 fill, PathStroke* stroke, Mesh* out)
	=> stroke_and_fill_path(feathering, self.points.array_view(), CLOSED, stroke, fill, &triangulate_convex_path, null, out);

<* Stroke the path as an open-ended line. *>
fn void Path.stroke_open(&self, float feathering, PathStroke* stroke, Mesh* out)
	=> stroke_path(feathering, self.points.array_view(), OPEN, stroke, out);

<* Stroke the path as a closed loop (returning to the first point). *>
fn void Path.stroke_closed(&self, float feathering, PathStroke* stroke, Mesh* out)
	=> stroke_path(feathering, self.points.array_view(), CLOSED, stroke, out);

<* Stroke the path, open or closed. *>
fn void Path.stroke(&self, float feathering, PathType path_type, PathStroke* stroke, Mesh* out)
	=> stroke_path(feathering, self.points.array_view(), path_type, stroke, out);

<*
 Fill the path, taken to be closed (i.e. returning to the start again).
 Calling this may reverse the points if they are in the wrong winding order. The preferred order is clockwise.
*>
fn void Path.fill(&self, float feathering, Color32 color, Mesh* out)
	=> fill_closed_path(feathering, self.points.array_view(), color, &triangulate_convex_path, null, out);

<* Maps a vertex position to a texture coordinate; `user` is passed through. *>
alias UvFromPosFn = fn Pos2(Pos2 pos, void* user);

<* Like `fill`, but with texturing: `uv_from_pos` (called with `user`) is called for each vertex position. *>
fn void Path.fill_with_uv(&self, float feathering, Color32 color, TextureId texture_id, UvFromPosFn uv_from_pos, void* user, Mesh* out)
	=> fill_closed_path_with_uv(feathering, self.points.array_view(), color, texture_id, uv_from_pos, user, out);

// ---------------------------------------------------------------------------
// path helpers

<* Helpers for constructing paths (Rust: `epaint::tessellator::path`). *>
module epaint::path;
import epaint, emath, std::collections::list, std::math @norecurse;

<* Overwrites `path` with the clockwise outline of a rounded rectangle (the radius is already clamped by `RoundedRect`). *>
fn void rounded_rectangle(List{Pos2}* path, RoundedRect rounded_rect)
{
	path.clear();
	Rect rect = rounded_rect.rect;
	CornerRadiusF32 cr = rounded_rect.corner_radius;
	Pos2 min = rect.min;
	Pos2 max = rect.max;
	if (cr == corner_radius_f32::ZERO)
	{
		path.reserve(4);
		path.push({ min.x, min.y }); // left top
		path.push({ max.x, min.y }); // right top
		path.push({ max.x, max.y }); // right bottom
		path.push({ min.x, max.y }); // left bottom
		return;
	}
	// We need to avoid duplicated vertices, because that leads to visual artifacts later.
	// Duplicated vertices can happen when one side is all rounding, with no straight edge between.
	float eps = (float)math::FLOAT_EPSILON * rect.size().max_elem();
	add_circle_quadrant(path, { max.x - cr.se, max.y - cr.se }, cr.se, 0.0f); // south east
	if (rect.width() <= cr.se + cr.sw + eps) path.remove_last(); // avoid duplicated vertex
	add_circle_quadrant(path, { min.x + cr.sw, max.y - cr.sw }, cr.sw, 1.0f); // south west
	if (rect.height() <= cr.sw + cr.nw + eps) path.remove_last();
	add_circle_quadrant(path, { min.x + cr.nw, min.y + cr.nw }, cr.nw, 2.0f); // north west
	if (rect.width() <= cr.nw + cr.ne + eps) path.remove_last();
	add_circle_quadrant(path, { max.x - cr.ne, min.y + cr.ne }, cr.ne, 3.0f); // north east
	if (rect.height() <= cr.ne + cr.se + eps) path.remove_last();
}

<*
 Add one quadrant of a circle:

 * quadrant 0: right bottom
 * quadrant 1: left bottom
 * quadrant 2: left top
 * quadrant 3: right top

 A radius <= 0 adds just the center.
*>
fn void add_circle_quadrant(List{Pos2}* path, Pos2 center, float radius, float quadrant)
{
	// These cutoffs are based on a high-dpi display; same cutoffs as in `Path.add_circle`.
	if (radius <= 0.0f)
	{
		path.push(center);
		return;
	}
	Vec2[] circle;
	if (radius <= 2.0f)
	{
		circle = &epaint::CIRCLE_8;
	}
	else if (radius <= 5.0f)
	{
		circle = &epaint::CIRCLE_16;
	}
	else if (radius < 18.0f)
	{
		circle = &epaint::CIRCLE_32;
	}
	else if (radius < 50.0f)
	{
		circle = &epaint::CIRCLE_64;
	}
	else
	{
		circle = &epaint::CIRCLE_128;
	}
	sz quarter = (circle.len - 1) / 4;
	sz offset = (sz)quadrant * quarter;
	foreach (n : circle[offset..offset + quarter]) path.push(center + n * radius);
}

// ---------------------------------------------------------------------------

module epaint;
import emath, ecolor, std::collections::list, std::collections::maybe, std::math @norecurse;

<* Whether a path's ends are connected. *>
enum PathType : char
{
	OPEN,
	CLOSED,
}

<* Tessellation quality options. *>
struct TessellationOptions
{
	<*
	 Use "feathering" to smooth out the edges of shapes as a form of anti-aliasing.

	 Feathering works by making each edge into a thin gradient into transparency.
	 The size of this edge is controlled by `feathering_size_in_pixels`.

	 This makes shapes appear smoother, but requires more triangles and is therefore slower.

	 This setting does not affect text.

	 Default: `true`.
	*>
	bool feathering;
	<*
	 The size of the feathering, in physical pixels.

	 The default, and suggested, value for this is `1.0`.
	 If you use a larger value, edges will appear blurry.
	*>
	float feathering_size_in_pixels;
	<*
	 If `true` (default) cull certain primitives before tessellating them.
	*>
	bool coarse_tessellation_culling;
	<*
	 If `true` (default), small filled circles will be optimized by using pre-rasterized circles
	 from the font atlas.
	*>
	bool prerasterized_discs;
	<*
	 If `true` (default) align text to the physical pixel grid.
	 This makes the text sharper on most platforms.
	*>
	bool round_text_to_pixels;
	<*
	 If `true` (default), align right-angled line segments to the physical pixel grid.

	 This makes the line segments appear crisp on any display.
	*>
	bool round_line_segments_to_pixels;
	<*
	 If `true` (default), align rectangles to the physical pixel grid.

	 This makes the rectangle strokes more crisp,
	 and makes filled rectangles tile perfectly (without feathering).

	 You can override this with `RectShape.round_to_pixels`.
	*>
	bool round_rects_to_pixels;
	<*
	 Output the clip rectangles to be painted.
	*>
	bool debug_paint_clip_rects;
	<*
	 Output the text-containing rectangles.
	*>
	bool debug_paint_text_rects;
	<*
	 If true, no clipping will be done.
	*>
	bool debug_ignore_clip_rects;
	<*
	 The maximum distance between the original curve and the flattened curve (default 0.1).
	*>
	float bezier_tolerance;
	<*
	 The default value is 1.0e-5, it is used during float compare.
	*>
	float epsilon;
	<*
	 If the `rayon` feature is activated (Rust), should we parallelize tessellation?
	 Has no effect here: C3 tessellates single-threaded.
	*>
	bool parallel_tessellation;
	<*
	 If `true`, invalid meshes will be silently ignored.
	 If `false`, invalid meshes will cause a panic.

	 The default is `false` to save performance.
	*>
	bool validate_meshes;
}

<* Rust: `TessellationOptions::default()` (also `tessellation_options::DEFAULT`). *>
const TessellationOptions TESSELLATION_OPTIONS_DEFAULT = {
	.feathering = true,
	.feathering_size_in_pixels = 1.0f,
	.coarse_tessellation_culling = true,
	.prerasterized_discs = true,
	.round_text_to_pixels = true,
	.round_line_segments_to_pixels = true,
	.round_rects_to_pixels = true,
	.debug_paint_text_rects = false,
	.debug_paint_clip_rects = false,
	.debug_ignore_clip_rects = false,
	.bezier_tolerance = 0.1f,
	.epsilon = 1.0e-5f,
	.parallel_tessellation = true,
	.validate_meshes = false,
};

<* Twice the signed area of a closed path, positive for clockwise (in screen space). *>
fn double cw_signed_area(PathPoint[] path) @private
{
	if (path.len == 0) return 0.0;
	Pos2 previous = path[^1].pos;
	double area = 0.0;
	foreach (p : path)
	{
		area += (double)(previous.x * p.pos.y - p.pos.x * previous.y);
		previous = p.pos;
	}
	return area;
}

<* Reverse the path and flip its normals: fixes the winding order. *>
fn void reverse_path(PathPoint[] path) @private
{
	sz n = path.len;
	for (sz i = 0; i < n / 2; i++) @swap(path[i], path[n - 1 - i]);
	foreach (&p : path) p.normal = -p.normal;
}

fn Pos2 rotate_band_point(Rot2 rotation, float x, float y) @private @inline => rotation * (Vec2){ x, y };

<*
 The next maximal run of a band (at least two valid points with strictly increasing `x`), starting the
 search at `*next`. Everything else in between is skipped (Rust: `BandRuns` iterator).
 @return? NO_MORE_ELEMENT
*>
fn BandPoint[]? next_band_run(BandPoint[] points, sz* next) @private
{
	while (*next < points.len)
	{
		sz start = *next;
		if (!points[start].is_valid())
		{
			*next = start + 1;
			continue;
		}
		sz end = start;
		while (end + 1 < points.len && points[end + 1].is_valid() && points[end].x < points[end + 1].x) end++;
		// The point that broke the run may still start the next one:
		*next = end + 1;
		if (start < end) return points[start..end];
	}
	return NO_MORE_ELEMENT~;
}

<*
 Triangulates the interior of a closed path: the path's `num_points` fill-colored vertices are in the mesh at
 `first_index + stride * i`, in path order. Their colors are already written, so it may also dim them
 (Rust: `FillTriangulation`, a `&dyn Fn`; `user` carries the closure state).
*>
alias FillTriangulationFn = fn void(Mesh* out, uint first_index, uint stride, uint num_points, void* user);

struct BandTriangulation @private
{
	BandPoint[] run;
	float min_width;
}

<*
 Triangulate the outline of one run of a band: the lower boundary, followed by the upper boundary backwards.
 Where the band was widened to `min_width` to survive the feathering and its own stroke, the fill is dimmed by
 as much as it was widened, so that a band pinching to nothing fades out.
*>
fn void triangulate_band_outline(Mesh* out, uint first_index, uint stride, uint num_points, void* user) @private
{
	BandTriangulation* bt = user;
	uint last = num_points - 1;
	for (uint i = 0; i + 1 < num_points / 2; i++)
	{
		out.add_triangle(first_index + stride * i, first_index + stride * (i + 1), first_index + stride * (last - i - 1));
		out.add_triangle(first_index + stride * i, first_index + stride * (last - i - 1), first_index + stride * (last - i));
	}
	if (0.0f < bt.min_width)
	{
		foreach (i, point : bt.run)
		{
			float width = point.y.span();
			if (width < bt.min_width)
			{
				// Fade out the fill when the width is below the feathering width
				float opacity = width / bt.min_width;
				uint[2] idx = { first_index + stride * (uint)i, first_index + stride * (last - (uint)i) };
				foreach (index : idx)
				{
					Color32* color = &out.vertices[(sz)index].color;
					*color = mul_color(*color, opacity);
				}
			}
		}
	}
}

<* Fan-triangulate a convex path. *>
fn void triangulate_convex_path(Mesh* out, uint first_index, uint stride, uint num_points, void* user) @private
{
	for (uint i = 2; i < num_points; i++) out.add_triangle(first_index, first_index + stride * (i - 1), first_index + stride * i);
}

<*
 Tessellate the given convex area into a polygon.
 Calling this may reverse the points if they are in the wrong winding order. The preferred order is clockwise.
*>
fn void fill_closed_path(float feathering, PathPoint[] path, Color32 fill_color, FillTriangulationFn triangulate, void* tri_user, Mesh* out) @private
{
	if (fill_color.same_as(color32::TRANSPARENT)) return;
	uint n = (uint)path.len;
	if (n < 3) return;
	if (0.0f < feathering)
	{
		if (cw_signed_area(path) < 0.0) reverse_path(path); // wrong winding order - fix
		out.reserve_triangles(3 * (sz)n);
		out.reserve_vertices(2 * (sz)n);
		uint idx_inner = (uint)out.vertices.len();
		uint idx_outer = idx_inner + 1;
		// The feathering:
		uint i0 = n - 1;
		for (uint i1 = 0; i1 < n; i1++)
		{
			PathPoint* p1 = &path[i1];
			Vec2 dm = p1.normal * (0.5f * feathering);
			out.colored_vertex(p1.pos - dm, fill_color);
			out.colored_vertex(p1.pos + dm, color32::TRANSPARENT);
			out.add_triangle(idx_inner + i1 * 2, idx_inner + i0 * 2, idx_outer + 2 * i0);
			out.add_triangle(idx_outer + i0 * 2, idx_outer + i1 * 2, idx_inner + 2 * i1);
			i0 = i1;
		}
		// The fill, last so that the triangulation can also see the vertices:
		triangulate(out, idx_inner, 2, n, tri_user);
	}
	else
	{
		out.reserve_triangles((sz)n);
		uint idx = (uint)out.vertices.len();
		foreach (p : path) out.vertices.push(vertex::untextured(p.pos, fill_color));
		triangulate(out, idx, 1, n, tri_user);
	}
}

<*
 Like `fill_closed_path`, but with texturing: `uv_from_pos` is called for each vertex position.
 @require color.same_as(color32::TRANSPARENT) || out.is_empty() || out.texture_id.eq(texture_id) : "Mixing different `texture_id` in the same mesh"
*>
fn void fill_closed_path_with_uv(float feathering, PathPoint[] path, Color32 color, TextureId texture_id, UvFromPosFn uv_from_pos, void* user, Mesh* out) @private
{
	if (color.same_as(color32::TRANSPARENT)) return;
	if (out.is_empty()) out.texture_id = texture_id;
	uint n = (uint)path.len;
	if (0.0f < feathering)
	{
		if (cw_signed_area(path) < 0.0) reverse_path(path); // wrong winding order - fix
		out.reserve_triangles(3 * (sz)n);
		out.reserve_vertices(2 * (sz)n);
		uint idx_inner = (uint)out.vertices.len();
		uint idx_outer = idx_inner + 1;
		// The fill:
		for (uint i = 2; i < n; i++) out.add_triangle(idx_inner + 2 * (i - 1), idx_inner, idx_inner + 2 * i);
		// The feathering:
		uint i0 = n - 1;
		for (uint i1 = 0; i1 < n; i1++)
		{
			PathPoint* p1 = &path[i1];
			Vec2 dm = p1.normal * (0.5f * feathering);
			Pos2 pos = p1.pos - dm;
			out.vertices.push({ pos, uv_from_pos(pos, user), color });
			pos = p1.pos + dm;
			out.vertices.push({ pos, uv_from_pos(pos, user), color32::TRANSPARENT });
			out.add_triangle(idx_inner + i1 * 2, idx_inner + i0 * 2, idx_outer + 2 * i0);
			out.add_triangle(idx_outer + i0 * 2, idx_outer + i1 * 2, idx_inner + 2 * i1);
			i0 = i1;
		}
	}
	else
	{
		out.reserve_triangles((sz)n);
		uint idx = (uint)out.vertices.len();
		foreach (p : path) out.vertices.push({ p.pos, uv_from_pos(p.pos, user), color });
		for (uint i = 2; i < n; i++) out.add_triangle(idx, idx + i - 1, idx + i);
	}
}

<* Tessellate the given path as a stroke with thickness. *>
fn void stroke_path(float feathering, PathPoint[] path, PathType path_type, PathStroke* stroke, Mesh* out) @private
	=> stroke_and_fill_path(feathering, path, path_type, stroke, color32::TRANSPARENT, &triangulate_convex_path, null, out);

fn Color32 mul_color(Color32 color, float factor) @private @inline
{
	// The fast gamma-space multiply also happens to be perceptually better. Win-win!
	return color.gamma_multiply(factor);
}

<* Add the six triangles joining cross-sections `i0` and `i1` of a four-vertex-wide stroke. *>
fn void add_quad_strip(Mesh* out, uint idx, uint i0, uint i1) @private @inline
{
	out.add_triangle(idx + 4 * i0 + 0, idx + 4 * i0 + 1, idx + 4 * i1 + 0);
	out.add_triangle(idx + 4 * i0 + 1, idx + 4 * i1 + 0, idx + 4 * i1 + 1);
	out.add_triangle(idx + 4 * i0 + 1, idx + 4 * i0 + 2, idx + 4 * i1 + 1);
	out.add_triangle(idx + 4 * i0 + 2, idx + 4 * i1 + 1, idx + 4 * i1 + 2);
	out.add_triangle(idx + 4 * i0 + 2, idx + 4 * i0 + 3, idx + 4 * i1 + 2);
	out.add_triangle(idx + 4 * i0 + 3, idx + 4 * i1 + 2, idx + 4 * i1 + 3);
}

<*
 Tessellate the given path as a stroke with thickness, with optional fill color.
 Calling this may reverse the points if they are in the wrong winding order. The preferred order is clockwise.
*>
fn void stroke_and_fill_path(float feathering, PathPoint[] path, PathType path_type, PathStroke* stroke, Color32 color_fill,
                             FillTriangulationFn triangulate, void* tri_user, Mesh* out) @private
{
	uint n = (uint)path.len;
	if (n < 2) return;
	bool has_fill = !color_fill.same_as(color32::TRANSPARENT);

	if (stroke.width == 0.0f)
	{
		// Skip the stroke, just fill.
		fill_closed_path(feathering, path, color_fill, triangulate, tri_user, out);
		return;
	}

	if (has_fill && cw_signed_area(path) < 0.0) reverse_path(path); // wrong winding order - fix

	if (stroke.color == color_mode::TRANSPARENT)
	{
		// Skip the stroke, just fill. But subtract the width from the path:
		switch (stroke.kind)
		{
			case INSIDE: foreach (&p : path) p.pos -= p.normal * stroke.width;
			case MIDDLE: foreach (&p : path) p.pos -= p.normal * (0.5f * stroke.width);
			case OUTSIDE: break;
		}
		fill_closed_path(feathering, path, color_fill, triangulate, tri_user, out);
		return;
	}

	uint idx = (uint)out.vertices.len();

	// Move the points so that the stroke is on middle of the path.
	switch (stroke.kind)
	{
		case INSIDE: foreach (&p : path) p.pos -= p.normal * (0.5f * stroke.width);
		case MIDDLE: break;
		case OUTSIDE: foreach (&p : path) p.pos += p.normal * (0.5f * stroke.width);
	}

	// Expand the bounding box to include the thickness of the path
	Rect uv_bbox = rect::NAN;
	if (stroke.color.kind == UV)
	{
		uv_bbox = rect::NOTHING;
		foreach (p : path) uv_bbox.extend_with(p.pos);
		uv_bbox = uv_bbox.expand(stroke.width * 0.5f + feathering);
	}
	ColorMode color_middle = stroke.color;
	Color32 color_outer = color32::TRANSPARENT;

	if (0.0f < feathering)
	{
		// We add a bit of an epsilon here, because when we round to pixels,
		// we can get rounding errors (unless pixels_per_point is an integer).
		// And it's better to err on the side of the nicer rendering with line caps
		// (the thin-line optimization has no line caps).
		bool thin_line = stroke.width <= 0.9f * feathering;
		if (thin_line)
		{
			// If the stroke is painted smaller than the pixel width (=feathering width), we risk severe aliasing.
			// Instead, we paint the stroke as a triangular ridge, two feather-widths wide,
			// and lessen the opacity of the middle part instead of making it thinner.
			if (has_fill && stroke.width < feathering)
			{
				// Compensate so that the filled area remains the same as without the artificially wide line.
				foreach (&p : path) p.pos += p.normal * (0.5f * (feathering - stroke.width));
			}
			float opacity = stroke.width / feathering;
			// We paint the line using three edges: outer, middle, fill.
			out.reserve_triangles(4 * (sz)n);
			out.reserve_vertices(3 * (sz)n);
			uint i0 = n - 1;
			for (uint i1 = 0; i1 < n; i1++)
			{
				bool connect_with_previous = path_type == CLOSED || i1 > 0;
				PathPoint p1 = path[i1];
				Pos2 p = p1.pos;
				Vec2 nn = p1.normal;
				out.colored_vertex(p + nn * feathering, color_outer);
				out.colored_vertex(p, mul_color(color_middle.color_at(uv_bbox, p), opacity));
				out.colored_vertex(p - nn * feathering, color_fill);
				if (connect_with_previous)
				{
					out.add_triangle(idx + 3 * i0 + 0, idx + 3 * i0 + 1, idx + 3 * i1 + 0);
					out.add_triangle(idx + 3 * i0 + 1, idx + 3 * i1 + 0, idx + 3 * i1 + 1);
					out.add_triangle(idx + 3 * i0 + 1, idx + 3 * i0 + 2, idx + 3 * i1 + 1);
					out.add_triangle(idx + 3 * i0 + 2, idx + 3 * i1 + 1, idx + 3 * i1 + 2);
				}
				i0 = i1;
			}
			if (has_fill)
			{
				out.reserve_triangles((sz)n - 2);
				triangulate(out, idx + 2, 3, n, tri_user);
			}
			return;
		}

		// Thick anti-aliased line, painted using four edges: outer, middle, middle, fill.
		float inner_rad = 0.5f * (stroke.width - feathering);
		float outer_rad = (stroke.width + feathering) * 0.5f;

		if (path_type == CLOSED)
		{
			out.reserve_triangles(6 * (sz)n);
			out.reserve_vertices(4 * (sz)n);
			uint i0 = n - 1;
			for (uint i1 = 0; i1 < n; i1++)
			{
				PathPoint p1 = path[i1];
				Pos2 p = p1.pos;
				Vec2 nn = p1.normal;
				out.colored_vertex(p + nn * outer_rad, color_outer);
				out.colored_vertex(p + nn * inner_rad, color_middle.color_at(uv_bbox, p + nn * inner_rad));
				out.colored_vertex(p - nn * inner_rad, color_middle.color_at(uv_bbox, p - nn * inner_rad));
				out.colored_vertex(p - nn * outer_rad, color_fill);
				add_quad_strip(out, idx, i0, i1);
				i0 = i1;
			}
			if (has_fill)
			{
				out.reserve_triangles((sz)n - 2);
				triangulate(out, idx + 3, 4, n, tri_user);
			}
			return;
		}

		// Open: anti-alias the ends by extruding the outer edge and adding two more triangles to each end.
		out.reserve_triangles(6 * (sz)n + 4);
		out.reserve_vertices(4 * (sz)n);
		{
			PathPoint end = path[0];
			Pos2 p = end.pos;
			Vec2 nn = end.normal;
			Vec2 back_extrude = nn.rot90() * feathering;
			out.colored_vertex(p + nn * outer_rad + back_extrude, color_outer);
			out.colored_vertex(p + nn * inner_rad, color_middle.color_at(uv_bbox, p + nn * inner_rad));
			out.colored_vertex(p - nn * inner_rad, color_middle.color_at(uv_bbox, p - nn * inner_rad));
			out.colored_vertex(p - nn * outer_rad + back_extrude, color_outer);
			out.add_triangle(idx + 0, idx + 1, idx + 2);
			out.add_triangle(idx + 0, idx + 2, idx + 3);
		}
		uint i0 = 0;
		for (uint i1 = 1; i1 < n - 1; i1++)
		{
			PathPoint point = path[i1];
			Pos2 p = point.pos;
			Vec2 nn = point.normal;
			out.colored_vertex(p + nn * outer_rad, color_outer);
			out.colored_vertex(p + nn * inner_rad, color_middle.color_at(uv_bbox, p + nn * inner_rad));
			out.colored_vertex(p - nn * inner_rad, color_middle.color_at(uv_bbox, p - nn * inner_rad));
			out.colored_vertex(p - nn * outer_rad, color_outer);
			add_quad_strip(out, idx, i0, i1);
			i0 = i1;
		}
		{
			uint i1 = n - 1;
			PathPoint end = path[i1];
			Pos2 p = end.pos;
			Vec2 nn = end.normal;
			Vec2 back_extrude = -nn.rot90() * feathering;
			out.colored_vertex(p + nn * outer_rad + back_extrude, color_outer);
			out.colored_vertex(p + nn * inner_rad, color_middle.color_at(uv_bbox, p + nn * inner_rad));
			out.colored_vertex(p - nn * inner_rad, color_middle.color_at(uv_bbox, p - nn * inner_rad));
			out.colored_vertex(p - nn * outer_rad + back_extrude, color_outer);
			add_quad_strip(out, idx, i0, i1);
			// The extension:
			out.add_triangle(idx + 4 * i1 + 0, idx + 4 * i1 + 1, idx + 4 * i1 + 2);
			out.add_triangle(idx + 4 * i1 + 0, idx + 4 * i1 + 2, idx + 4 * i1 + 3);
		}
		return;
	}

	// not anti-aliased:
	out.reserve_triangles(2 * (sz)n);
	out.reserve_vertices(2 * (sz)n);
	uint last_index = path_type == CLOSED ? n : n - 1;
	for (uint i = 0; i < last_index; i++)
	{
		out.add_triangle(idx + (2 * i + 0) % (2 * n), idx + (2 * i + 1) % (2 * n), idx + (2 * i + 2) % (2 * n));
		out.add_triangle(idx + (2 * i + 2) % (2 * n), idx + (2 * i + 1) % (2 * n), idx + (2 * i + 3) % (2 * n));
	}
	bool thin_line = stroke.width <= feathering;
	if (thin_line)
	{
		// Fade out thin lines rather than making them thinner
		float opacity = stroke.width / feathering;
		float radius = feathering * 0.5f;
		foreach (p : path)
		{
			out.colored_vertex(p.pos + p.normal * radius, mul_color(stroke.color.color_at(uv_bbox, p.pos + p.normal * radius), opacity));
			out.colored_vertex(p.pos - p.normal * radius, mul_color(stroke.color.color_at(uv_bbox, p.pos - p.normal * radius), opacity));
		}
	}
	else
	{
		float radius = stroke.width * 0.5f;
		foreach (p : path)
		{
			out.colored_vertex(p.pos + p.normal * radius, stroke.color.color_at(uv_bbox, p.pos + p.normal * radius));
			out.colored_vertex(p.pos - p.normal * radius, stroke.color.color_at(uv_bbox, p.pos - p.normal * radius));
		}
	}
	if (has_fill)
	{
		// We need to create new vertices, because the ones we used for the stroke have the wrong color.
		// Shrink to ignore the stroke…
		foreach (&p : path) p.pos -= p.normal * (0.5f * stroke.width);
		// …then fill:
		fill_closed_path(feathering, path, color_fill, triangulate, tri_user, out);
	}
}

// ---------------------------------------------------------------------------
// Tessellator

<*
 Converts `Shape`s into triangles (`Mesh`). For performance reasons it is smart to reuse the same `Tessellator`.
 Rust keeps the fields private; they are public here. `allocator` (C3 only) is used for the produced meshes
 and the scratch buffers.
*>
struct Tessellator
{
	float pixels_per_point;
	TessellationOptions options;
	<*
	 Size of the font texture, for normalizing glyph uv coordinates.
	*>
	sz[<2>] font_tex_size;
	<*
	 See `TextureAtlas.prepared_discs`. Not owned.
	*>
	PreparedDisc[] prepared_discs;
	<*
	 Size of feathering in points. Normally the size of a physical pixel. 0.0 if disabled.
	*>
	float feathering;
	<*
	 Only used for culling.
	*>
	Rect clip_rect;
	List{Pos2} scratchpad_points;
	Path scratchpad_path;
	Allocator allocator;
}

<*
 Prepare the tessellator (Rust: `Tessellator::new`; see `tessellator::new`).

 @param allocator : "used for the produced meshes and scratch buffers (normally the frame allocator)"
 @param pixels_per_point : "number of physical pixels to each logical point"
 @param options : "tessellation quality"
 @param font_tex_size : "size of the font texture: required to normalize glyph uv rectangles when tessellating text"
 @param prepared_discs : "what `TextureAtlas.prepared_discs` returns; can safely be empty"
*>
fn void Tessellator.init(&self, Allocator allocator, float pixels_per_point, TessellationOptions options, sz[<2>] font_tex_size, PreparedDisc[] prepared_discs = {})
{
	*self = {
		.pixels_per_point = pixels_per_point,
		.options = options,
		.font_tex_size = font_tex_size,
		.prepared_discs = prepared_discs,
		.feathering = options.feathering ? options.feathering_size_in_pixels * (1.0f / pixels_per_point) : 0.0f,
		.clip_rect = rect::EVERYTHING,
		.allocator = allocator,
	};
	self.scratchpad_path.points.init(allocator);
	self.scratchpad_points.init(allocator);
}

<* Set the `Rect` to use for culling. *>
fn void Tessellator.set_clip_rect(&self, Rect clip_rect) => self.clip_rect = clip_rect;

<* Round to the nearest physical pixel boundary (not in Rust: `point.round_to_pixels(ppp)`). *>
fn float Tessellator.round_to_pixel(&self, float point) => point.round_to_pixels(self.pixels_per_point);
<* Round both coordinates to physical pixel boundaries (not in Rust: `pos.round_to_pixels(ppp)`). *>
fn Pos2 Tessellator.round_pos_to_pixel(&self, Pos2 p) => p.round_to_pixels(self.pixels_per_point);
<* Round to the center of a physical pixel (not in Rust: `point.round_to_pixel_center(ppp)`). *>
fn float Tessellator.round_to_pixel_center(&self, float point) => point.round_to_pixel_center(self.pixels_per_point);

<* Tessellate a clipped shape into a list of primitives (`VEC` shapes are flattened, callbacks and clears emitted as-is). *>
fn void Tessellator.tessellate_clipped_shape(&self, ClippedShape clipped_shape, ClippedPrimitiveList* out_primitives)
{
	Rect clip_rect = clipped_shape.clip_rect;
	Shape* shape = &clipped_shape.shape;
	TSTransform transform = clipped_shape.effective_transform();
	if (!clip_rect.is_positive()) return; // skip empty clip rectangles
	if (!transform.is_valid()) return;

	switch (shape.kind)
	{
		case VEC:
			foreach (s : shape.vec) self.tessellate_clipped_shape({ clip_rect, s, transform }, out_primitives);
			return;
		case CALLBACK:
			PaintCallback callback = shape.callback;
			callback.rect = transform * callback.rect;
			out_primitives.push({ clip_rect, primitive::callback(callback) });
			return;
		case CLEAR:
			out_primitives.push({ clip_rect, primitive::clear(transform * shape.clear) });
			return;
		default:
			break;
	}

	bool start_new_mesh = true;
	if (out_primitives.len() > 0)
	{
		ClippedPrimitive* last = &(*out_primitives)[out_primitives.len() - 1];
		start_new_mesh = !last.clip_rect.eq(clip_rect) || last.primitive.kind != MESH || !last.primitive.mesh.texture_id.eq(shape.texture_id());
	}
	if (start_new_mesh) out_primitives.push({ clip_rect, primitive::mesh(mesh::new(self.allocator)) });

	Mesh* out_mesh = &(*out_primitives)[out_primitives.len() - 1].primitive.mesh;
	if (transform.scaling == 1.0f && transform.translation.x == 0.0f && transform.translation.y == 0.0f)
	{
		self.clip_rect = clip_rect;
		self.tessellate_shape(shape, out_mesh);
	}
	else
	{
		// Tessellate in the shape's own coordinate space, so that everything lands on the pixel grid there,
		// and only then move the finished vertices into place.
		// Culling has to happen in that same space, so map the clip rect back into it:
		self.clip_rect = transform.inverse() * clip_rect;
		sz vertex_start = out_mesh.vertices.len();
		self.tessellate_shape(shape, out_mesh);
		for (sz i = vertex_start; i < out_mesh.vertices.len(); i++) out_mesh.vertices[i].pos = transform * out_mesh.vertices[i].pos;
	}
}

<*
 Tessellate a single `Shape` into a `Mesh`.

 `shape` is the shape to tessellate; triangles are appended to `out`.
 Panics if the shape is a `CALLBACK` or `CLEAR` shape (Rust also for `Shape::Vec`, which is
 recursed into here). For those, use `tessellate_clipped_shape` instead.
*>
fn void Tessellator.tessellate_shape(&self, Shape* shape, Mesh* out)
{
	switch (shape.kind)
	{
		case NOOP: break;
		case VEC: foreach (&s : shape.vec) self.tessellate_shape(s, out);
		case CIRCLE: self.tessellate_circle(shape.circle, out);
		case ELLIPSE: self.tessellate_ellipse(shape.ellipse, out);
		case MESH:
			if (self.options.validate_meshes && !shape.mesh.is_valid()) return;
			if (self.options.coarse_tessellation_culling && !self.clip_rect.intersects(shape.mesh.calc_bounds())) return;
			out.append_ref(&shape.mesh);
		case LINE_SEGMENT: self.tessellate_line_segment(shape.line_segment.points, shape.line_segment.stroke, out);
		case PATH: self.tessellate_path(&shape.path, out);
		case BAND: self.tessellate_band(&shape.band, out);
		case RECT: self.tessellate_rect(&shape.rect, out);
		case TEXT:
			if (self.options.debug_paint_text_rects)
			{
				Rect r = shape.text.galley.rect.translate(shape.text.pos);
				RectShape debug = rect_shape::stroke(r, corner_radius::same(2), { 0.5f, color32::GREEN }, OUTSIDE);
				self.tessellate_rect(&debug, out);
			}
			self.tessellate_text(&shape.text, out);
		case QUADRATIC_BEZIER: self.tessellate_quadratic_bezier(&shape.quadratic_bezier, out);
		case CUBIC_BEZIER: self.tessellate_cubic_bezier(&shape.cubic_bezier, out);
		case CALLBACK: unreachable("Shape::Callback passed to Tessellator");
		case CLEAR: unreachable("Shape::Clear passed to Tessellator");
	}
}

<*
 Tessellate a single `CircleShape` into a `Mesh` (small filled circles use the pre-rasterized discs).

 `shape` is the circle to tessellate; triangles are appended to `out`.
*>
fn void Tessellator.tessellate_circle(&self, CircleShape shape, Mesh* out)
{
	Pos2 center = shape.center;
	float radius = shape.radius;
	Color32 fill = shape.fill;
	Stroke stroke = shape.stroke;
	if (radius <= 0.0f) return;
	if (self.options.coarse_tessellation_culling && !self.clip_rect.expand(radius + stroke.width).contains(center)) return;

	if (self.options.prerasterized_discs && !fill.same_as(color32::TRANSPARENT))
	{
		float radius_px = radius * self.pixels_per_point;
		// strike the right balance between some circles becoming too blurry, and some too sharp.
		float cutoff_radius = radius_px * math::pow(2.0f, 0.25f);
		// Find the right disc radius for a crisp edge:
		foreach (disc : self.prepared_discs)
		{
			if (cutoff_radius <= disc.r)
			{
				float side = radius_px * disc.w / (self.pixels_per_point * disc.r);
				out.add_rect_with_uv(rect::from_center_size(center, { side, side }), disc.uv, fill);
				if (stroke.is_empty()) return; // we are done
				// we still need to do the stroke
				fill = color32::TRANSPARENT; // don't fill again below
				break;
			}
		}
	}

	PathStroke path_stroke = path_stroke::from_stroke(stroke).outside();
	self.scratchpad_path.clear();
	self.scratchpad_path.add_circle(center, radius);
	self.scratchpad_path.fill_and_stroke(self.feathering, fill, &path_stroke, out);
}

<*
 Tessellate a single `EllipseShape` into a `Mesh`.

 `shape` is the ellipse to tessellate; triangles are appended to `out`.
*>
fn void Tessellator.tessellate_ellipse(&self, EllipseShape shape, Mesh* out)
{
	Pos2 center = shape.center;
	Vec2 radius = shape.radius;
	if (radius.x <= 0.0f || radius.y <= 0.0f) return;
	if (self.options.coarse_tessellation_culling
		&& !self.clip_rect.expand2(radius + (Vec2){ shape.stroke.width, shape.stroke.width }).contains(center)) return;

	// Get the max pixel radius
	uint max_radius = (uint)(radius.max_elem() * self.pixels_per_point);
	// Ensure there is at least 8 points in each quarter of the ellipse
	uint num_points = math::max(8u, max_radius / 16);
	// Create an ease ratio based the ellipses a and b
	float ratio = math::clamp((radius.y / radius.x) * 0.5f, 0.0f, 1.0f);

	// Generate points between 0 and pi/2
	List{Vec2} quarter;
	quarter.init(self.allocator, (sz)num_points);
	defer quarter.free();
	for (uint i = 1; i < num_points; i++)
	{
		float percent = (float)i / (float)num_points;
		// Ease the percent value, concentrating points around tight bends
		float eased = 2.0f * (percent - percent * percent) * ratio + percent * percent;
		// Scale the ease to the quarter
		float t = eased * (float)math::PI * 0.5f;
		quarter.push({ radius.x * math::cos(t), radius.y * math::sin(t) });
	}

	// Build the ellipse from the 4 known vertices, filling arcs between them by mirroring the points between 0 and pi/2
	List{Pos2}* points = &self.scratchpad_points;
	points.clear();
	points.push(center + (Vec2){ radius.x, 0.0f });
	foreach (p : quarter) points.push(center + p);
	points.push(center + (Vec2){ 0.0f, radius.y });
	foreach_r (p : quarter) points.push(center + (Vec2){ -p.x, p.y });
	points.push(center + (Vec2){ -radius.x, 0.0f });
	foreach (p : quarter) points.push(center - p);
	points.push(center + (Vec2){ 0.0f, -radius.y });
	foreach_r (p : quarter) points.push(center + (Vec2){ p.x, -p.y });

	// Apply rotation if angle is non-zero
	if (shape.angle != 0.0f)
	{
		Rot2 rot = rot2::from_angle(shape.angle);
		foreach (&point : *points) *point = center + rot * (*point - center);
	}

	PathStroke path_stroke = path_stroke::from_stroke(shape.stroke).outside();
	self.scratchpad_path.clear();
	self.scratchpad_path.add_line_loop(points.array_view());
	self.scratchpad_path.fill_and_stroke(self.feathering, shape.fill, &path_stroke, out);
}

<*
 Tessellate a single `Mesh` into a `Mesh`.

 `mesh` is the mesh to tessellate; triangles are appended to `out`. Invalid or culled meshes are skipped.
*>
fn void Tessellator.tessellate_mesh(&self, Mesh* mesh, Mesh* out)
{
	if (!mesh.is_valid()) return;
	if (self.options.coarse_tessellation_culling && !self.clip_rect.intersects(mesh.calc_bounds())) return;
	out.append_ref(mesh);
}

<*
 Tessellate a line segment between the two points with the given stroke into a `Mesh`.

 Triangles are appended to `out`.
*>
fn void Tessellator.tessellate_line_segment(&self, Pos2[2] points, Stroke stroke, Mesh* out)
{
	if (stroke.is_empty()) return;
	if (self.options.coarse_tessellation_culling && !self.clip_rect.intersects(rect::from_two_pos(points[0], points[1]).expand(stroke.width))) return;

	if (self.options.round_line_segments_to_pixels)
	{
		float ppp = self.pixels_per_point;
		float quarter_pixel = 0.25f * self.feathering; // Used to avoid fence post problem.
		Pos2* a = &points[0];
		Pos2* b = &points[1];
		if (a.x == b.x)
		{
			// Vertical line
			float x = a.x;
			stroke.round_center_to_pixel(ppp, &x);
			a.x = x;
			b.x = x;
			// Often the ends of the line are exactly on a pixel boundary, but we extend line segments with a
			// cap that is a pixel wide… so first shrink the line segment (a quarter pixel on each end),
			// then round to pixel center, to avoid the fence-post-problem on average.
			if (a.y < b.y)
			{
				a.y = (a.y + quarter_pixel).round_to_pixel_center(ppp);
				b.y = (b.y - quarter_pixel).round_to_pixel_center(ppp);
			}
			else
			{
				a.y = (a.y - quarter_pixel).round_to_pixel_center(ppp);
				b.y = (b.y + quarter_pixel).round_to_pixel_center(ppp);
			}
		}
		if (a.y == b.y)
		{
			// Horizontal line
			float y = a.y;
			stroke.round_center_to_pixel(ppp, &y);
			a.y = y;
			b.y = y;
			if (a.x < b.x)
			{
				a.x = (a.x + quarter_pixel).round_to_pixel_center(ppp);
				b.x = (b.x - quarter_pixel).round_to_pixel_center(ppp);
			}
			else
			{
				a.x = (a.x - quarter_pixel).round_to_pixel_center(ppp);
				b.x = (b.x + quarter_pixel).round_to_pixel_center(ppp);
			}
		}
	}

	PathStroke path_stroke = path_stroke::from_stroke(stroke);
	self.scratchpad_path.clear();
	self.scratchpad_path.add_line_segment(points);
	self.scratchpad_path.stroke_open(self.feathering, &path_stroke, out);
}

<*
 Tessellate a single `PathShape` into a `Mesh`.

 `path_shape` is the path to tessellate; triangles are appended to `out`.
*>
fn void Tessellator.tessellate_path(&self, PathShape* path_shape, Mesh* out)
{
	if (path_shape.points.len < 2) return;
	if (self.options.coarse_tessellation_culling && !path_shape.visual_bounding_rect().intersects(self.clip_rect)) return;
	self.scratchpad_path.clear();
	if (path_shape.closed)
	{
		self.scratchpad_path.add_line_loop(path_shape.points);
		self.scratchpad_path.fill_and_stroke(self.feathering, path_shape.fill, &path_shape.stroke, out);
	}
	else
	{
		assert(path_shape.fill.same_as(color32::TRANSPARENT), "You asked to fill a path that is not closed. That makes no sense.");
		self.scratchpad_path.add_open_points(path_shape.points);
		self.scratchpad_path.stroke(self.feathering, OPEN, &path_shape.stroke, out);
	}
}

<* Tessellate a single `BandShape` into a `Mesh`. *>
fn void Tessellator.tessellate_band(&self, BandShape* band_shape, Mesh* out)
{
	if (self.options.coarse_tessellation_culling && !band_shape.visual_bounding_rect().intersects(self.clip_rect)) return;
	if (!math::is_finite(band_shape.angle)) return;
	Rot2 rotation = rot2::from_angle(band_shape.angle);

	// Shrink the shape to make room for the stroke, as needed:
	float inset;
	switch (band_shape.stroke_kind)
	{
		case INSIDE: inset = band_shape.stroke.width;
		case MIDDLE: inset = 0.5f * band_shape.stroke.width;
		case OUTSIDE: inset = 0.0f;
	}

	PathStroke stroke = path_stroke::from_stroke(band_shape.stroke).with_kind(OUTSIDE);
	sz next = 0;
	while (try run = next_band_run(band_shape.points, &next))
	{
		// A clockwise outline of the run: the lower boundary, then the upper boundary backwards.
		List{Pos2}* pts = &self.scratchpad_points;
		pts.clear();
		pts.reserve(2 * run.len);
		foreach (point : run) pts.push(rotate_band_point(rotation, point.x, band_shrink(point.y, inset).min));
		foreach_r (point : run) pts.push(rotate_band_point(rotation, point.x, band_shrink(point.y, inset).max));

		self.scratchpad_path.clear();
		self.scratchpad_path.add_line_loop(pts.array_view());

		// A band is rarely convex, so it brings its own triangulation. Everything else - the feathering, and
		// letting the stroke cover the edge of the fill - is shared with the other closed shapes.
		BandTriangulation bt = { run, self.feathering };
		stroke_and_fill_path(self.feathering, self.scratchpad_path.points.array_view(), CLOSED, &stroke, band_shape.fill,
		                     &triangulate_band_outline, &bt, out);
	}
}

fn Rangef band_shrink(Rangef y, float inset) @private
{
	float center = y.center();
	float width = math::max(y.span() - 2.0f * inset, 0.0f);
	return { center - 0.5f * width, center + 0.5f * width };
}

struct RectUv @private
{
	Rect rect;
	Rect uv;
}

fn Pos2 rect_uv_from_pos(Pos2 p, void* user) @private
{
	RectUv* r = user;
	return { emath::remap(p.x, r.rect.x_range(), r.uv.x_range()), emath::remap(p.y, r.rect.y_range(), r.uv.y_range()) };
}

<*
 Tessellate a single `RectShape` into a `Mesh` (rounding, blur, stroke kind, rotation and texture).

 `rect_shape` is the rectangle to tessellate; triangles are appended to `out`.
*>
fn void Tessellator.tessellate_rect(&self, RectShape* rect_shape, Mesh* out)
{
	if (self.options.coarse_tessellation_culling && !rect_shape.visual_bounding_rect().intersects(self.clip_rect)) return;

	Rect rect = rect_shape.rect;
	CornerRadiusF32 corner_radius = corner_radius_f32::from_u8s(rect_shape.corner_radius);
	Color32 fill = rect_shape.fill;
	Stroke stroke = rect_shape.stroke;
	StrokeKind stroke_kind = rect_shape.stroke_kind;
	bool round_to_pixels = rect_shape.round_to_pixels.has_value ? rect_shape.round_to_pixels.value : self.options.round_rects_to_pixels;
	float blur_width = rect_shape.blur_width;
	float angle = rect_shape.angle;

	if (stroke.width == 0.0f) stroke.color = color32::TRANSPARENT;

	// It is common to (sometimes accidentally) create an infinitely sized rectangle. Make sure we can handle that:
	rect.min = rect.min.at_least({ -1e7f, -1e7f });
	rect.max = rect.max.at_most({ 1e7f, 1e7f });

	if (!stroke.is_empty())
	{
		// Check if the stroke covers the whole rectangle
		Rect rect_with_stroke;
		switch (stroke_kind)
		{
			case INSIDE: rect_with_stroke = rect;
			case MIDDLE: rect_with_stroke = rect.expand(stroke.width * 0.5f);
			case OUTSIDE: rect_with_stroke = rect.expand(stroke.width);
		}
		if (rect_with_stroke.size().min_elem() <= 2.0f * stroke.width + 0.5f * self.feathering)
		{
			// The stroke covers the fill: make this a fill-only shape, using the stroke color as the new fill color.
			rect = rect_with_stroke;
			// We blend so that if the stroke is semi-transparent, the fill still shines through.
			fill = stroke.color;
			stroke = epaint::STROKE_NONE;
		}
	}

	if (angle == 0.0f && stroke.is_empty() && out.texture_id.eq(TEXTURE_DEFAULT))
	{
		// Approximate thin rectangles with line segments. This is important so that thin rectangles look good.
		if (rect.width() <= 2.0f * self.feathering)
		{
			self.tessellate_line_segment({ rect.center_top(), rect.center_bottom() }, { rect.width(), fill }, out);
			return;
		}
		if (rect.height() <= 2.0f * self.feathering)
		{
			self.tessellate_line_segment({ rect.left_center(), rect.right_center() }, { rect.height(), fill }, out);
			return;
		}
	}

	// Important: round to pixels BEFORE modifying/applying stroke_kind
	if (round_to_pixels)
	{
		// The rounding is aware of the stroke kind: it tries to divine the intentions of the user.
		switch (stroke_kind)
		{
			case INSIDE:
				// The rect defines the _outside_ of the stroke: put it on a pixel boundary, so that
				// rectangles with `INSIDE` strokes tile without pixel overlap.
				rect = rect.round_to_pixels(self.pixels_per_point);
			case MIDDLE:
				// Optimize for crisp and symmetric strokes.
				stroke.round_rect_to_pixel(self.pixels_per_point, &rect);
			case OUTSIDE:
				// Put the inside of the stroke on a pixel boundary: crisp stroke inside and fill.
				rect = rect.round_to_pixels(self.pixels_per_point);
		}
	}

	float old_feathering = self.feathering;
	if (self.feathering < blur_width)
	{
		// We accomplish the blur by using a larger-than-normal feathering.
		// The tessellator can't handle blurring/feathering larger than the smallest side of the rect.
		float eps = 0.1f; // avoid numerical problems
		blur_width = math::max(math::min(blur_width, rect.size().min_elem() - eps - 2.0f * stroke.width), 0.0f);
		corner_radius += 0.5f * blur_width;
		self.feathering = math::max(self.feathering, blur_width);
	}

	{
		// Modify `rect` so that it represents the OUTER border. We do this because `path::rounded_rectangle`
		// uses the corner radius to pick the fidelity/resolution of the corner.
		CornerRadiusF32 original_cr = corner_radius;
		switch (stroke_kind)
		{
			case INSIDE: break;
			case MIDDLE:
				rect = rect.expand(stroke.width * 0.5f);
				corner_radius += stroke.width * 0.5f;
			case OUTSIDE:
				rect = rect.expand(stroke.width);
				corner_radius += stroke.width;
		}
		stroke_kind = INSIDE;

		// A small corner_radius is incompatible with a wide stroke, because the small bend will be extruded
		// inwards and cross itself. If the user asks for _any_ corner_radius, they get at least this:
		float min_inside_cr = 0.1f; // Large enough to avoid numerical issues
		float min_outside_cr = stroke.width + min_inside_cr;
		float extra_cr_tweak = 0.4f; // Otherwise is doesn't _feel_ enough.
		corner_radius.nw = original_cr.nw == 0.0f ? 0.0f : math::max(corner_radius.nw + extra_cr_tweak, min_outside_cr);
		corner_radius.ne = original_cr.ne == 0.0f ? 0.0f : math::max(corner_radius.ne + extra_cr_tweak, min_outside_cr);
		corner_radius.sw = original_cr.sw == 0.0f ? 0.0f : math::max(corner_radius.sw + extra_cr_tweak, min_outside_cr);
		corner_radius.se = original_cr.se == 0.0f ? 0.0f : math::max(corner_radius.se + extra_cr_tweak, min_outside_cr);
	}

	Path* path = &self.scratchpad_path;
	path.clear();
	path::rounded_rectangle(&self.scratchpad_points, rounded_rect::new(rect, corner_radius));

	// Apply rotation if angle is non-zero
	if (angle != 0.0f)
	{
		Rot2 rot = rot2::from_angle(angle);
		Pos2 center = rect.center();
		foreach (&point : self.scratchpad_points) *point = center + rot * (*point - center);
	}

	path.add_line_loop(self.scratchpad_points.array_view());
	PathStroke path_stroke = path_stroke::from_stroke(stroke).with_kind(stroke_kind);

	if (rect_shape.brush.has_value)
	{
		// Textured fill (the stroke kind is always INSIDE here)
		Rect fill_rect = rect.shrink(stroke.width);
		if (fill_rect.is_positive())
		{
			RectUv ruv = { rect, rect_shape.brush.value.uv };
			path.fill_with_uv(self.feathering, fill, rect_shape.brush.value.fill_texture_id, &rect_uv_from_pos, &ruv, out);
		}
		if (!stroke.is_empty()) path.stroke_closed(self.feathering, &path_stroke, out);
	}
	else
	{
		// Stroke and maybe fill
		path.fill_and_stroke(self.feathering, fill, &path_stroke, out);
	}

	self.feathering = old_feathering; // restore
}

<*
 Tessellate a single `TextShape` into a `Mesh`: copies the galley's row meshes, normalizing the uv
 coordinates and applying colors.

 `text_shape` is the text to tessellate; triangles are appended to `out`.
*>
fn void Tessellator.tessellate_text(&self, TextShape* text_shape, Mesh* out)
{
	Galley* galley = text_shape.galley;
	if (!galley || galley.is_empty()) return;
	if (text_shape.opacity_factor <= 0.0f) return;
	// Note: if `galley.pixels_per_point != self.pixels_per_point` the text shapes should have been recreated (Rust logs a warning).

	out.vertices.reserve(galley.num_vertices);
	out.indices.reserve(galley.num_indices);

	// The contents of the galley are already snapped to pixel coordinates,
	// but we need to make sure the galley ends up on the start of a physical pixel:
	Pos2 galley_pos = self.options.round_text_to_pixels ? text_shape.pos.round_to_pixels(self.pixels_per_point) : text_shape.pos;
	Vec2 uv_normalizer = { 1.0f / (float)self.font_tex_size[0], 1.0f / (float)self.font_tex_size[1] };
	float angle = text_shape.angle;
	Rot2 rotator = rot2::from_angle(angle);
	float opacity_factor = text_shape.opacity_factor;

	foreach (&row : galley.rows)
	{
		if (row.visuals.mesh.is_empty()) continue;
		Pos2 final_row_pos = galley_pos + rotator * row.pos;
		Rect row_rect = row.visuals.mesh_bounds;
		if (angle != 0.0f) row_rect = row_rect.rotate_bb(rotator);
		row_rect = row_rect.translate(final_row_pos);
		// culling individual lines of text is important, since a single text shape can span hundreds of lines.
		if (self.options.coarse_tessellation_culling && !self.clip_rect.intersects(row_rect)) continue;

		uint index_offset = (uint)out.vertices.len();
		// Color glyphs (e.g. color emoji) must keep their own color.
		// Rows rarely have any, so check once per row before searching per vertex.
		bool row_has_color_glyphs = false;
		foreach (&g : row.glyphs)
		{
			if (g.is_color)
			{
				row_has_color_glyphs = true;
				break;
			}
		}
		sz[2] glyph_range = row.visuals.glyph_vertex_range;

		foreach (index : row.visuals.mesh.indices) out.indices.push(index + index_offset);
		foreach (i, vertex : row.visuals.mesh.vertices)
		{
			Color32 color = vertex.color;
			bool in_glyph_range = glyph_range[0] <= i && i < glyph_range[1];
			if (text_shape.override_text_color.has_value)
			{
				// Only override the glyph color (not background color, strike-through color, etc)
				if (in_glyph_range) color = text_shape.override_text_color.value;
			}
			else if (color.same_as(color32::PLACEHOLDER))
			{
				color = text_shape.fallback_color;
			}
			if (row_has_color_glyphs && in_glyph_range && is_color_glyph_vertex(row.glyphs.array_view(), i))
			{
				// Don't tint: keep the glyph's own color, but respect the text alpha.
				color = color32::from_white_alpha(color.a);
			}
			if (opacity_factor < 1.0f) color = color.gamma_multiply(opacity_factor);
			Vec2 offset = angle == 0.0f ? vertex.pos : rotator * vertex.pos;
			out.vertices.push({ final_row_pos + offset, vertex.uv * uv_normalizer, color });
		}

		if (!(text_shape.underline == epaint::STROKE_NONE))
		{
			self.tessellate_line_segment({ row_rect.left_bottom(), row_rect.right_bottom() }, text_shape.underline, out);
		}
	}
}

<*
 Is vertex `vertex_index` part of a color glyph? `first_vertex` is non-decreasing along `glyphs`, so binary search
 for the glyph owning this vertex. Glyphs without pixels emit no vertices and share `first_vertex` with the next
 glyph, so take the last match.
*>
fn bool is_color_glyph_vertex(Glyph[] glyphs, sz vertex_index) @private
{
	// partition_point: the first glyph with first_vertex > vertex_index
	sz lo = 0;
	sz hi = glyphs.len;
	while (lo < hi)
	{
		sz mid = lo + (hi - lo) / 2;
		if ((sz)glyphs[mid].first_vertex <= vertex_index)
		{
			lo = mid + 1;
		}
		else
		{
			hi = mid;
		}
	}
	if (lo == 0) return false;
	Glyph* g = &glyphs[lo - 1];
	return g.is_color && !g.uv_rect.is_nothing();
}

<*
 Tessellate a single `QuadraticBezierShape` into a `Mesh`.

 `quadratic_shape` is the shape to tessellate; triangles are appended to `out`.
*>
fn void Tessellator.tessellate_quadratic_bezier(&self, QuadraticBezierShape* quadratic_shape, Mesh* out)
{
	if (self.options.coarse_tessellation_culling && !quadratic_shape.visual_bounding_rect().intersects(self.clip_rect)) return;
	Pos2[] points = quadratic_shape.flatten(self.options.bezier_tolerance, self.allocator);
	self.tessellate_bezier_complete(points, quadratic_shape.fill, quadratic_shape.closed, &quadratic_shape.stroke, out);
}

<*
 Tessellate a single `CubicBezierShape` into a `Mesh`.

 `cubic_shape` is the shape to tessellate; triangles are appended to `out`.
*>
fn void Tessellator.tessellate_cubic_bezier(&self, CubicBezierShape* cubic_shape, Mesh* out)
{
	if (self.options.coarse_tessellation_culling && !cubic_shape.visual_bounding_rect().intersects(self.clip_rect)) return;
	Pos2[][] points_vec = cubic_shape.flatten_closed(self.options.bezier_tolerance, self.options.epsilon, self.allocator);
	foreach (points : points_vec) self.tessellate_bezier_complete(points, cubic_shape.fill, cubic_shape.closed, &cubic_shape.stroke, out);
}

<* Internal: tessellate the flattened points of a bezier curve (fill when closed, then stroke). *>
fn void Tessellator.tessellate_bezier_complete(&self, Pos2[] points, Color32 fill, bool closed, PathStroke* stroke, Mesh* out)
{
	if (points.len < 2) return;
	self.scratchpad_path.clear();
	if (closed)
	{
		self.scratchpad_path.add_line_loop(points);
		self.scratchpad_path.fill_and_stroke(self.feathering, fill, stroke, out);
	}
	else
	{
		assert(fill.same_as(color32::TRANSPARENT), "You asked to fill a bezier path that is not closed. That makes no sense.");
		self.scratchpad_path.add_open_points(points);
		self.scratchpad_path.stroke(self.feathering, OPEN, stroke, out);
	}
}

<*
 Turns `Shape`s into sets of triangles.

 The given shapes are tessellated in the same order as they are given.
 They are batched together by clip rectangle (and texture).
 Everything is allocated with the tessellator's allocator.

 @return "a list of clip rectangles with matching `Mesh` (or callback / clear primitives)"
*>
fn ClippedPrimitiveList Tessellator.tessellate_shapes(&self, ClippedShape[] shapes)
{
	ClippedPrimitiveList clipped_primitives;
	clipped_primitives.init(self.allocator);
	foreach (clipped_shape : shapes) self.tessellate_clipped_shape(clipped_shape, &clipped_primitives);

	if (self.options.debug_paint_clip_rects) clipped_primitives = self.add_clip_rects(&clipped_primitives);
	if (self.options.debug_ignore_clip_rects)
	{
		foreach (&p : clipped_primitives) p.clip_rect = rect::EVERYTHING;
	}

	// retain:
	sz j = 0;
	for (sz i = 0; i < clipped_primitives.len(); i++)
	{
		ClippedPrimitive* p = &clipped_primitives[i];
		bool keep;
		switch (p.primitive.kind)
		{
			case MESH: keep = !p.primitive.mesh.is_empty();
			case CALLBACK: keep = true;
			case CLEAR: keep = p.primitive.clear.intersects(p.clip_rect);
		}
		if (p.clip_rect.is_positive() && keep) clipped_primitives[j++] = *p;
	}
	while (clipped_primitives.len() > j) clipped_primitives.remove_last();

	foreach (&p : clipped_primitives)
	{
		if (p.primitive.kind == MESH) assert(p.primitive.mesh.is_valid(), "Tessellator generated invalid Mesh");
	}
	return clipped_primitives;
}

<* Each primitive followed by a mesh outlining its clip rectangle (for `debug_paint_clip_rects`). *>
fn ClippedPrimitiveList Tessellator.add_clip_rects(&self, ClippedPrimitiveList* clipped_primitives)
{
	self.clip_rect = rect::EVERYTHING;
	Stroke stroke = { 2.0f, color32::from_rgb(150, 255, 150) };
	ClippedPrimitiveList result;
	result.init(self.allocator);
	foreach (p : *clipped_primitives)
	{
		Mesh clip_rect_mesh = mesh::new(self.allocator);
		Shape s = shape::rect_stroke(p.clip_rect, corner_radius::ZERO, stroke, OUTSIDE);
		self.tessellate_shape(&s, &clip_rect_mesh);
		result.push(p);
		result.push({ rect::EVERYTHING, primitive::mesh(clip_rect_mesh) });
	}
	return result;
}

<* Constructors of `Tessellator` (Rust: `Tessellator::new`). *>
module epaint::tessellator;
import epaint;

<*
 A tessellator ready for `tessellate_shapes` (Rust: `Tessellator::new`):
 `Tessellator t = tessellator::new(tmem, ppp, epaint::TESSELLATION_OPTIONS_DEFAULT, font_tex_size, prepared_discs);`

 @param allocator : "used for the produced meshes and scratch buffers (normally the frame allocator)"
 @param pixels_per_point : "number of physical pixels to each logical point"
 @param options : "tessellation quality"
 @param font_tex_size : "size of the font texture: required to normalize glyph uv rectangles when tessellating text"
 @param prepared_discs : "what `TextureAtlas.prepared_discs` returns; can safely be empty"
*>
fn Tessellator new(Allocator allocator, float pixels_per_point, TessellationOptions options, sz[<2>] font_tex_size, PreparedDisc[] prepared_discs = {})
{
	Tessellator t;
	t.init(allocator, pixels_per_point, options, font_tex_size, prepared_discs);
	return t;
}

<* Rust: `TessellationOptions::default()`. *>
module epaint::tessellation_options;
import epaint;

<* Rust: `TessellationOptions::default()`. *>
const TessellationOptions DEFAULT = epaint::TESSELLATION_OPTIONS_DEFAULT;
