<*
 The widget styling framework: painting a `WidgetLook` (a C3 extension).

 A look becomes one `Shape` (a list): outer shadows, the fill (solid, or a gradient mesh with an
 anti-aliased edge), the nine-slice background image, inset shadows, the border (egui's rect stroke when all
 sides agree, a ring mesh otherwise) and the outline / focus ring. Meshes and lists are allocated with the
 allocator passed in: the frame allocator, as they only live for the pass.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse, std::collections::list;

<* Segments of a rounded corner of radius `r` (the same count is used for every polygon of a look, so rings line up). *>
fn int corner_segments(float r) => r <= 0.5f ? 1 : (int)math::clamp(math::ceil(r * 0.5f), 2.0f, 16.0f);

<*
 The outline of a rounded rectangle, clockwise on screen (y down) from the top-left corner. Each corner (in
 CSS order top-left, top-right, bottom-right, bottom-left) gets `segments[i] + 1` points, so two polygons built
 with the same `segments` have matching vertices. Points are appended to `out`; `side_of` (if given) receives the
 side each point belongs to (0 top, 1 right, 2 bottom, 3 left: the first half of a corner arc belongs to the
 side before it, the second half to the side after it).
*>
fn void rounded_rect_polygon(List{Pos2}* out, Rect rect, float[<4>] radius, int[4] segments, List{char}* side_of = null)
{
	float max_r = 0.5f * math::min(rect.width(), rect.height());
	Pos2[4] centers;
	float[4] r;
	for (int i = 0; i < 4; i++) r[i] = math::clamp(radius[i], 0.0f, math::max(max_r, 0.0f));
	centers[0] = { rect.min.x + r[0], rect.min.y + r[0] };
	centers[1] = { rect.max.x - r[1], rect.min.y + r[1] };
	centers[2] = { rect.max.x - r[2], rect.max.y - r[2] };
	centers[3] = { rect.min.x + r[3], rect.max.y - r[3] };
	// Start angles (y down): top-left arc runs from 180 to 270 degrees, etc.
	float[4] start = { (float)math::PI, 1.5f * (float)math::PI, 0.0f, 0.5f * (float)math::PI };
	for (int c = 0; c < 4; c++)
	{
		int n = segments[c];
		for (int k = 0; k <= n; k++)
		{
			float a = start[c] + 0.5f * (float)math::PI * (float)k / (float)n;
			out.push(centers[c] + (Vec2){ math::cos(a), math::sin(a) } * r[c]);
			if (side_of) side_of.push((char)(2 * k < n ? (c + 3) % 4 : c));
		}
	}
}

<* The segment counts for `radius`, shared by all polygons of one look. *>
fn int[4] look_segments(float[<4>] radius)
{
	int[4] s;
	for (int i = 0; i < 4; i++) s[i] = corner_segments(radius[i]);
	return s;
}

<* Outward unit normals of a clockwise (on screen) polygon, averaged at the vertices. *>
fn void polygon_normals(Pos2[] poly, List{Vec2}* out) @private
{
	usz n = poly.len;
	for (usz i = 0; i < n; i++)
	{
		Pos2 prev = poly[(i + n - 1) % n];
		Pos2 next = poly[(i + 1) % n];
		Vec2 e0 = poly[i] - prev;
		Vec2 e1 = next - poly[i];
		Vec2 n0 = e0.length() > 1e-6f ? (Vec2){ e0.y, -e0.x }.normalized() : (Vec2){ 0, 0 };
		Vec2 n1 = e1.length() > 1e-6f ? (Vec2){ e1.y, -e1.x }.normalized() : (Vec2){ 0, 0 };
		Vec2 m = n0 + n1;
		float len = m.length();
		out.push(len > 1e-6f ? m / len : n0);
	}
}

<*
 Clip a convex polygon to the half-plane `dot(p, dir) >= c` (Sutherland-Hodgman), appending the result to `out`.
*>
fn void clip_half_plane(Pos2[] poly, Vec2 dir, float c, List{Pos2}* out)
{
	usz n = poly.len;
	for (usz i = 0; i < n; i++)
	{
		Pos2 a = poly[i];
		Pos2 b = poly[(i + 1) % n];
		float da = a.dot(dir) - c;
		float db = b.dot(dir) - c;
		if (da >= 0) out.push(a);
		if ((da >= 0) != (db >= 0))
		{
			float t = da / (da - db);
			out.push(a + (b - a) * t);
		}
	}
}

<* Add a convex polygon to `mesh` as a triangle fan, each vertex colored by the fill at its position. *>
fn void mesh_fan(Mesh* mesh, Pos2[] poly, StyleFill* fill, Rect rect, float opacity) @private
{
	if (poly.len < 3) return;
	uint base = (uint)mesh.vertices.len();
	foreach (p : poly) mesh.colored_vertex(p, fill.color_at(fill.t_at(rect, p)).gamma_multiply(opacity));
	for (uint i = 1; i + 1 < (uint)poly.len; i++) mesh.add_triangle(base, base + i, base + i + 1);
}

<*
 Fill the convex polygon `poly` (laid out over `rect`) with a gradient. Linear gradients are exact: the polygon
 is cut into one band per pair of stops, in which the color is affine. Radial gradients use a polar grid from
 the center. The edge gets a `feathering`-wide anti-aliasing ring.
*>
fn void fill_gradient(Mesh* mesh, Pos2[] poly, StyleFill* fill, Rect rect, float feathering, float opacity, Allocator allocator)
{
	if (poly.len < 3) return;
	List{Vec2} normals;
	normals.init(allocator, poly.len);
	polygon_normals(poly, &normals);
	List{Pos2} inner;
	inner.init(allocator, poly.len);
	float half = 0.5f * feathering;
	foreach (i, p : poly) inner.push(p - normals[i] * half);
	if (fill.kind == LINEAR)
	{
		Vec2 d = gradient_direction(fill.angle);
		Vec2 hs = rect.size() * 0.5f;
		float half_len = math::abs(hs.x * d.x) + math::abs(hs.y * d.y);
		float c0 = rect.center().dot(d);
		// t(p) = (dot(p, d) - c0) / (2 half_len) + 0.5, so t = s  <=>  dot(p, d) = c0 + (s - 0.5) * 2 half_len.
		float[STYLE_MAX_STOPS + 1] cuts;
		usz ncuts = 0;
		for (usz i = 0; i < fill.stop_count; i++) cuts[ncuts++] = c0 + (fill.stops[i].pos - 0.5f) * 2.0f * half_len;
		List{Pos2} a;
		a.init(allocator, poly.len + 4);
		List{Pos2} b;
		b.init(allocator, poly.len + 4);
		for (usz band = 0; band <= ncuts; band++)
		{
			a.clear();
			b.clear();
			// Band between cuts[band - 1] and cuts[band] (open at the ends).
			Pos2[] cur = inner.array_view();
			if (band > 0)
			{
				clip_half_plane(cur, d, cuts[band - 1], &a);
				cur = a.array_view();
			}
			if (band < ncuts)
			{
				clip_half_plane(cur, -d, -cuts[band], &b);
				cur = b.array_view();
			}
			mesh_fan(mesh, cur, fill, rect, opacity);
		}
	}
	else
	{
		Pos2 c = rect.min + rect.size() * fill.center;
		int rings = 12 + (int)fill.stop_count * 2;
		uint center_idx = (uint)mesh.vertices.len();
		mesh.colored_vertex(c, fill.color_at(0).gamma_multiply(opacity));
		uint n = (uint)inner.len();
		for (int k = 1; k <= rings; k++)
		{
			float s = (float)k / (float)rings;
			foreach (p : inner)
			{
				Pos2 q = c + (p - c) * s;
				mesh.colored_vertex(q, fill.color_at(fill.t_at(rect, q)).gamma_multiply(opacity));
			}
		}
		for (uint i = 0; i < n; i++)
		{
			uint j = (i + 1) % n;
			mesh.add_triangle(center_idx, center_idx + 1 + i, center_idx + 1 + j);
			for (int k = 1; k < rings; k++)
			{
				uint r0 = center_idx + 1 + (uint)(k - 1) * n;
				uint r1 = r0 + n;
				mesh.add_triangle(r0 + i, r1 + i, r1 + j);
				mesh.add_triangle(r0 + i, r1 + j, r0 + j);
			}
		}
	}
	// Anti-aliasing ring: inner edge colored, outer edge transparent.
	uint base = (uint)mesh.vertices.len();
	uint n = (uint)poly.len;
	foreach (i, p : inner)
	{
		mesh.colored_vertex(p, fill.color_at(fill.t_at(rect, p)).gamma_multiply(opacity));
		mesh.colored_vertex(poly[i] + normals[i] * half, color32::TRANSPARENT);
	}
	for (uint i = 0; i < n; i++)
	{
		uint j = (i + 1) % n;
		mesh.add_triangle(base + 2 * i, base + 2 * i + 1, base + 2 * j + 1);
		mesh.add_triangle(base + 2 * i, base + 2 * j + 1, base + 2 * j);
	}
}

<* Add a ring between two polygons with the same vertex count; vertex colors given per point. *>
fn void mesh_ring(Mesh* mesh, Pos2[] outer, Pos2[] inner, Color32[] outer_colors, Color32[] inner_colors) @private
{
	uint n = (uint)outer.len;
	if (n < 3 || inner.len != n) return;
	uint base = (uint)mesh.vertices.len();
	for (uint i = 0; i < n; i++)
	{
		mesh.colored_vertex(outer[i], outer_colors[i]);
		mesh.colored_vertex(inner[i], inner_colors[i]);
	}
	for (uint i = 0; i < n; i++)
	{
		uint j = (i + 1) % n;
		mesh.add_triangle(base + 2 * i, base + 2 * j, base + 2 * j + 1);
		mesh.add_triangle(base + 2 * i, base + 2 * j + 1, base + 2 * i + 1);
	}
}

<* Nine-slice `tex` into `rect`: the `slice` insets (texture pixels: top right bottom left) keep their size in points, the middle stretches. *>
fn void nine_slice(Mesh* mesh, Rect rect, StyleTexture tex, float[<4>] slice, Color32 tint)
{
	if (tex.size.x <= 0 || tex.size.y <= 0) return;
	float[<4>] d = slice;
	// Shrink the destination insets if the rect is smaller than the corners.
	float sx = d[1] + d[3] > rect.width() && d[1] + d[3] > 0 ? rect.width() / (d[1] + d[3]) : 1.0f;
	float sy = d[0] + d[2] > rect.height() && d[0] + d[2] > 0 ? rect.height() / (d[0] + d[2]) : 1.0f;
	float[4] xs = { rect.min.x, rect.min.x + d[3] * sx, rect.max.x - d[1] * sx, rect.max.x };
	float[4] ys = { rect.min.y, rect.min.y + d[0] * sy, rect.max.y - d[2] * sy, rect.max.y };
	float[4] us = { 0, slice[3] / tex.size.x, 1 - slice[1] / tex.size.x, 1 };
	float[4] vs = { 0, slice[0] / tex.size.y, 1 - slice[2] / tex.size.y, 1 };
	for (int j = 0; j < 3; j++)
	{
		for (int i = 0; i < 3; i++)
		{
			Rect r = rect::from_min_max({ xs[i], ys[j] }, { xs[i + 1], ys[j + 1] });
			if (r.width() <= 0 || r.height() <= 0) continue;
			mesh.add_rect_with_uv(r, rect::from_min_max({ us[i], vs[j] }, { us[i + 1], vs[j + 1] }), tint);
		}
	}
}

<*
 The shapes that paint `look` over `rect` (the widget's rect; `expansion` is applied here), allocated with
 `allocator`. `ctx` resolves background textures and `pixels_per_point` sets the anti-aliasing width.
*>
fn Shape WidgetLook.to_shape(&self, Rect rect, Context* ctx, Allocator allocator)
{
	LookValues* v = &self.v;
	rect = rect.expand(v.expansion);
	float ppp = ctx ? ctx.input_.pixels_per_point : 1.0f;
	if (ppp <= 0) ppp = 1.0f;
	float feathering = 1.0f / ppp;
	float opacity = math::clamp(v.opacity, 0.0f, 1.0f);
	CornerRadius cr = v.corner_radius();
	int[4] seg = look_segments(v.radius);
	List{Shape} shapes;
	shapes.init(allocator, 8);

	// Outer shadows, behind everything.
	foreach (sh : v.shadows[:v.shadow_count])
	{
		if (sh.inset || sh.color == color32::TRANSPARENT) continue;
		Rect sr = rect.translate(sh.offset).expand(sh.spread);
		CornerRadius scr = cr + (char)math::clamp(math::round(sh.spread), 0.0f, 255.0f);
		shapes.push(shape::from(rect_shape::filled(sr, scr, sh.color.gamma_multiply(opacity)).with_blur_width(sh.blur)));
	}

	// Fill.
	if (v.fill.is_gradient())
	{
		Mesh m = mesh::new(allocator);
		List{Pos2} poly;
		poly.init(allocator, 64);
		rounded_rect_polygon(&poly, rect, v.radius, seg);
		fill_gradient(&m, poly.array_view(), &v.fill, rect, feathering, opacity, allocator);
		shapes.push(shape::mesh(m));
	}
	else if (v.fill.is_visible())
	{
		shapes.push(shape::rect_filled(rect, cr, v.fade(v.fill.average_color())));
	}

	// Background image (nine-slice).
	if (self.props.has(BACKGROUND_IMAGE) && self.props.background_image.len > 0 && ctx && ctx.style_engine_)
	{
		if (try tex = ctx.style_engine_.texture(ctx, self.props.background_image))
		{
			Mesh m = mesh::with_texture(allocator, tex.id);
			Color32 tint = self.props.has(BACKGROUND_TINT) ? self.props.background_tint : color32::WHITE;
			nine_slice(&m, rect, tex, self.props.has(BACKGROUND_SLICE) ? self.props.background_slice : (float[<4>]){ 0, 0, 0, 0 }, v.fade(tint));
			shapes.push(shape::mesh(m));
		}
	}

	// Inset shadows: a solid ring from the edge to the shifted, shrunk hole, then a soft ring fading inwards.
	foreach (sh : v.shadows[:v.shadow_count])
	{
		if (!sh.inset || sh.color == color32::TRANSPARENT) continue;
		Color32 col = sh.color.gamma_multiply(opacity);
		Rect hole = rect.shrink(sh.spread).translate(sh.offset);
		hole = hole.intersect(rect);
		if (hole.width() <= 0 || hole.height() <= 0) hole = rect::from_center_size(rect.center(), { 0, 0 });
		float[<4>] hole_r = v.radius - sh.spread;
		hole_r = math::max(hole_r, (float[<4>]){ 0, 0, 0, 0 });
		List{Pos2} outer;
		outer.init(allocator, 64);
		rounded_rect_polygon(&outer, rect, v.radius, seg);
		List{Pos2} mid;
		mid.init(allocator, 64);
		rounded_rect_polygon(&mid, hole, hole_r, seg);
		Mesh m = mesh::new(allocator);
		sz n = outer.len();
		Color32[] solid = alloc::new_array(allocator, Color32, n);
		Color32[] clear = alloc::new_array(allocator, Color32, n);
		foreach (&c : solid) *c = col;
		foreach (&c : clear) *c = color32::TRANSPARENT;
		mesh_ring(&m, outer.array_view(), mid.array_view(), solid, solid);
		if (sh.blur > 0)
		{
			Rect soft = hole.shrink(math::min(sh.blur, 0.5f * math::min(hole.width(), hole.height())));
			List{Pos2} inner;
			inner.init(allocator, 64);
			rounded_rect_polygon(&inner, soft, math::max(hole_r - sh.blur, (float[<4>]){ 0, 0, 0, 0 }), seg);
			mesh_ring(&m, mid.array_view(), inner.array_view(), solid, clear);
		}
		shapes.push(shape::mesh(m));
	}

	// Border.
	bool any_border = false;
	for (int i = 0; i < 4; i++) if (v.border_width[i] > 0 && v.border_color[i] != color32::TRANSPARENT) any_border = true;
	if (any_border)
	{
		if (v.uniform_border())
		{
			shapes.push(shape::rect_stroke(rect, cr, { v.border_width[0], v.fade(v.border_color[0]) }, INSIDE));
		}
		else
		{
			List{Pos2} outer;
			outer.init(allocator, 64);
			List{char} sides;
			sides.init(allocator, 64);
			rounded_rect_polygon(&outer, rect, v.radius, seg, &sides);
			Rect in_rect = rect::from_min_max(rect.min + (Vec2){ v.border_width[3], v.border_width[0] }, rect.max - (Vec2){ v.border_width[1], v.border_width[2] });
			float[<4>] in_r = {
				math::max(v.radius[0] - math::max(v.border_width[3], v.border_width[0]), 0.0f),
				math::max(v.radius[1] - math::max(v.border_width[0], v.border_width[1]), 0.0f),
				math::max(v.radius[2] - math::max(v.border_width[1], v.border_width[2]), 0.0f),
				math::max(v.radius[3] - math::max(v.border_width[2], v.border_width[3]), 0.0f),
			};
			List{Pos2} inner;
			inner.init(allocator, 64);
			rounded_rect_polygon(&inner, in_rect, in_r, seg);
			sz n = outer.len();
			Color32[] colors = alloc::new_array(allocator, Color32, n);
			foreach (i, &c : colors)
			{
				char side = sides[i];
				*c = v.border_width[side] > 0 ? v.fade(v.border_color[side]) : color32::TRANSPARENT;
			}
			Mesh m = mesh::new(allocator);
			mesh_ring(&m, outer.array_view(), inner.array_view(), colors, colors);
			shapes.push(shape::mesh(m));
		}
	}

	// Outline / focus ring, outside the box.
	if (v.outline_width > 0 && v.outline_color != color32::TRANSPARENT)
	{
		char grow = (char)math::clamp(math::round(v.outline_offset), 0.0f, 255.0f);
		shapes.push(shape::rect_stroke(rect.expand(v.outline_offset), cr + grow, { v.outline_width, v.fade(v.outline_color) }, OUTSIDE));
	}
	if (shapes.len() == 1) return shapes[0];
	return shape::vec(shapes.array_view());
}
