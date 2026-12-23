<*
 Painter: paints shapes on a layer, clipped to a rectangle (egui/src/painter.rs).
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<*
 Helper to paint shapes and text to a specific region on a specific layer.

 All coordinates are screen coordinates in the unit points (one point can consist of many physical pixels).

 A Painter never outlives a single frame/pass.
*>
struct Painter
{
	<* Source of fonts and destination of shapes (the owning context). *>
	Context* ctx;
	<* Where we paint. *>
	LayerId layer_id;
	<*
	 Everything painted in this Painter will be clipped against this. This means nothing outside of this rectangle
	 will be visible on screen.
	*>
	Rect clip_rect;
	<*
	 All shapes have their colors modified with `Color32.gamma_multiply` with this value as the factor. This is used
	 to make interfaces semi-transparent (e.g. for disabled UI).
	*>
	float opacity;
	bool invisible;    // see `set_invisible` (Rust: `fade_to_color == Some(TRANSPARENT)`)
}

<* A copy painting to another layer: redirect where you are painting. Rust: `Painter::with_layer_id`. *>
fn Painter Painter.with_layer_id(self, LayerId layer_id)
{
	self.layer_id = layer_id;
	return self;
}
<*
 Redirect where you are painting. Rust: `Painter::set_layer_id`.

 It is undefined behavior to change the layer of the painter of a `Ui`.
*>
fn void Painter.set_layer_id(&self, LayerId layer_id) => self.layer_id = layer_id;
<* If `false`, nothing you paint will show up. Also checks the context's `will_discard`. Rust: `Painter::is_visible`. *>
fn bool Painter.is_visible(&self) => !self.invisible && !(self.ctx && self.ctx.will_discard());
<* Make nothing added to the painter from now on visible (shapes become no-ops). Rust: `Painter::set_invisible`. *>
fn void Painter.set_invisible(&self) => self.invisible = true;
<*
 Constrain the rectangle in which we can paint. Rust: `Painter::shrink_clip_rect`.

 Short for `painter.set_clip_rect(painter.clip_rect.intersect(new_clip_rect))`. See also `set_clip_rect`.
*>
fn void Painter.shrink_clip_rect(&self, Rect new_clip_rect) => self.clip_rect = self.clip_rect.intersect(new_clip_rect);
<* Read-only access to the shared fonts. Rust: `Painter::fonts`. *>
fn void Painter.fonts(&self, FontsFn reader, void* user = null) => reader(self.ctx.fonts(), user);
<* Read-write access to the shared fonts. Rust: `Painter::fonts_mut`. *>
fn void Painter.fonts_mut(&self, FontsFn writer, void* user = null) => self.ctx.fonts_mut(writer, user);

<*
 Create a painter for a sub-region of this Painter.

 The clip rect of the returned painter will be the intersection of the given rectangle and the `clip_rect` of the
 parent painter.
*>
fn Painter Painter.with_clip_rect(self, Rect rect)
{
	self.clip_rect = self.clip_rect.intersect(rect);
	return self;
}
<*
 Replace the clip rectangle. Everything painted in this Painter will be clipped against it.

 Warning: growing the clip rect might cause unexpected results! When in doubt, use `shrink_clip_rect` instead.
*>
fn void Painter.set_clip_rect(&self, Rect rect) => self.clip_rect = rect;
<*
 Set the opacity (alpha multiplier) of everything painted by this painter from this point forward.
 Rust: `Painter::set_opacity`.

 `o` must be between 0.0 and 1.0 (it is clamped), where 0.0 means fully transparent (i.e. invisible) and 1.0 means
 fully opaque. See also `multiply_opacity`.
*>
fn void Painter.set_opacity(&self, float o)
{
	if (math::is_finite(o)) self.opacity = math::clamp(o, 0.0f, 1.0f);
}
<*
 Like `set_opacity`, but multiplies the given value `o` (clamped to 0..1) with the current opacity.
 Rust: `Painter::multiply_opacity`.
*>
fn void Painter.multiply_opacity(&self, float o)
{
	if (math::is_finite(o)) self.opacity *= math::clamp(o, 0.0f, 1.0f);
}
<* The context's style. *>
fn Style* Painter.style(&self) => &self.ctx.style;
<* Number of physical pixels for each logical UI point. *>
fn float Painter.pixels_per_point(&self) => self.ctx.input().pixels_per_point;
<* Round a coordinate to the nearest physical pixel edge. *>
fn float Painter.round_to_pixel(&self, float point)
{
	float ppp = self.pixels_per_point();
	return math::round(point * ppp) / ppp;
}
<*
 Round `point` to the center of the nearest physical pixel. Useful for pixel-perfect rendering of lines that are one
 pixel wide (or any odd number of pixels).
*>
fn float Painter.round_to_pixel_center(&self, float point)
{
	float ppp = self.pixels_per_point();
	return (math::round(point * ppp - 0.5f) + 0.5f) / ppp;
}
<* Round a position to the nearest physical pixel. *>
fn Pos2 Painter.round_pos_to_pixels(&self, Pos2 p) => { self.round_to_pixel(p.x), self.round_to_pixel(p.y) };

<* Apply the painter's opacity to a color. *>
fn Color32 Painter.fade(&self, Color32 c) => self.opacity < 1.0f ? c.gamma_multiply(self.opacity) : c;

<*
 Paint any shape.

 It is up to the caller to make sure there is room for this. Can be used for free painting.

 NOTE: all coordinates are screen coordinates!
*>
fn void Painter.add(&self, Shape shape)
{
	if (self.opacity <= 0.0f || self.invisible) return;
	if (self.opacity < 1.0f) shape.multiply_opacity(self.opacity);
	self.ctx.layer_shapes(self.layer_id).push(clipped_shape::new(self.clip_rect, shape));
}

<* Reserve a place in the paint order for a shape that is only known later (e.g. a frame background whose size depends on its contents). Fill it with `set`. Rust: `painter.add(Shape::Noop)`. *>
fn sz Painter.add_placeholder(&self)
{
	ClippedShapeList* list = self.ctx.layer_shapes(self.layer_id);
	list.push(clipped_shape::new(self.clip_rect, shape::NOOP));
	return list.len() - 1;
}

<* Modify an existing shape: replace the shape at `index` (from `add_placeholder`). *>
fn void Painter.set(&self, sz index, Shape shape)
{
	if (self.opacity <= 0.0f || self.invisible) return;
	if (self.opacity < 1.0f) shape.multiply_opacity(self.opacity);
	ClippedShapeList* list = self.ctx.layer_shapes(self.layer_id);
	if (index < list.len()) (*list)[index] = clipped_shape::new(self.clip_rect, shape);
}

<* Add many shapes at once. Rust: `Painter::extend`. *>
fn void Painter.extend(&self, Shape[] shapes)
{
	foreach (shape : shapes) self.add(shape);
}

<* Access all shapes added so far this frame on this painter's layer: `reader` is called for each. Rust: `Painter::for_each_shape`. *>
fn void Painter.for_each_shape(&self, ClippedShapeFn reader, void* user = null)
{
	PaintList*? list = self.ctx.graphics_.get(self.layer_id);
	if (catch list) return;
	foreach (&c : list.list) reader(c, user);
}

<* `ColorMode` with its solid color multiplied by `f` (uv-colored modes are left alone, as in Rust). *>
fn void ColorMode.multiply_opacity(&self, float f)
{
	if (self.kind == SOLID) self.solid = self.solid.gamma_multiply(f);
}

<* Multiply the opacity of all colors of the shape by `f` (Rust: `egui::painter::multiply_opacity`). *>
fn void Shape.multiply_opacity(&self, float f)
{
	Shape* s = self;
	switch (s.kind)
	{
		case NOOP: break;
		case VEC: foreach (&sub : s.vec) sub.multiply_opacity(f);
		case CIRCLE:
			s.circle.fill = s.circle.fill.gamma_multiply(f);
			s.circle.stroke.color = s.circle.stroke.color.gamma_multiply(f);
		case ELLIPSE:
			s.ellipse.fill = s.ellipse.fill.gamma_multiply(f);
			s.ellipse.stroke.color = s.ellipse.stroke.color.gamma_multiply(f);
		case LINE_SEGMENT: s.line_segment.stroke.color = s.line_segment.stroke.color.gamma_multiply(f);
		case PATH:
			s.path.fill = s.path.fill.gamma_multiply(f);
			s.path.stroke.color.multiply_opacity(f);
		case BAND:
			s.band.fill = s.band.fill.gamma_multiply(f);
			s.band.stroke.color = s.band.stroke.color.gamma_multiply(f);
		case RECT:
			s.rect.fill = s.rect.fill.gamma_multiply(f);
			s.rect.stroke.color = s.rect.stroke.color.gamma_multiply(f);
		case TEXT: s.text.opacity_factor *= f;
		case MESH: foreach (&v : s.mesh.vertices) v.color = v.color.gamma_multiply(f);
		case QUADRATIC_BEZIER:
			s.quadratic_bezier.fill = s.quadratic_bezier.fill.gamma_multiply(f);
			s.quadratic_bezier.stroke.color.multiply_opacity(f);
		case CUBIC_BEZIER:
			s.cubic_bezier.fill = s.cubic_bezier.fill.gamma_multiply(f);
			s.cubic_bezier.stroke.color.multiply_opacity(f);
		case CALLBACK: break;
		case CLEAR: break;
	}
}

<* Paint a rectangle with fill and stroke. See also `rect_filled` and `rect_stroke`. *>
fn void Painter.rect(&self, Rect rect, CornerRadius cr, Color32 fill, Stroke stroke, StrokeKind kind = INSIDE)
	=> self.add(shape::rect(rect, cr, fill, stroke, kind));
<* Paint a filled rectangle. *>
fn void Painter.rect_filled(&self, Rect rect, CornerRadius cr, Color32 fill) => self.add(shape::rect_filled(rect, cr, fill));
<* Paint the outline of a rectangle. *>
fn void Painter.rect_stroke(&self, Rect rect, CornerRadius cr, Stroke stroke, StrokeKind kind = INSIDE)
	=> self.add(shape::rect_stroke(rect, cr, stroke, kind));
<* Paint a circle with fill and stroke. *>
fn void Painter.circle(&self, Pos2 center, float radius, Color32 fill, Stroke stroke)
	=> self.add(shape::from((CircleShape){ center, radius, fill, stroke }));
<* Paint a filled circle. *>
fn void Painter.circle_filled(&self, Pos2 center, float radius, Color32 fill) => self.add(shape::circle_filled(center, radius, fill));
<* Paint the outline of a circle. *>
fn void Painter.circle_stroke(&self, Pos2 center, float radius, Stroke stroke) => self.add(shape::circle_stroke(center, radius, stroke));
<* Paints a line from the first point `a` to the second `b`. *>
fn void Painter.line_segment(&self, Pos2 a, Pos2 b, Stroke stroke) => self.add(shape::line_segment(a, b, stroke));
<* Paint a horizontal line. *>
fn void Painter.hline(&self, Rangef x, float y, Stroke stroke) => self.add(shape::hline(x, y, stroke));
<* Paint a vertical line. *>
fn void Painter.vline(&self, float x, Rangef y, Stroke stroke) => self.add(shape::vline(x, y, stroke));

<*
 Paints a line connecting the points; the points are copied into the frame allocator.

 NOTE: all coordinates are screen coordinates!
*>
fn void Painter.line(&self, Pos2[] points, Stroke stroke)
	=> self.add(shape::line(alloc::clone_slice(self.ctx.frame_alloc, points), stroke));

<* Paint a filled convex polygon; the points are copied into the frame allocator. Rust: `Shape::convex_polygon`. *>
fn void Painter.convex_polygon(&self, Pos2[] points, Color32 fill, Stroke stroke)
	=> self.add(shape::convex_polygon(alloc::clone_slice(self.ctx.frame_alloc, points), fill, stroke));

<* Show an arrow starting at `origin` and going in the direction of `vec`, with the length `vec.length()`. *>
fn void Painter.arrow(&self, Pos2 origin, Vec2 vec, Stroke stroke)
{
	Vec2 dir = vec.normalized();
	float tip_length = vec.length() / 4.0f;
	Pos2 tip = origin + vec;
	Vec2 l = { dir.x * 0.866f - dir.y * 0.5f, dir.x * 0.5f + dir.y * 0.866f };   // rotate 30 degrees
	Vec2 r = { dir.x * 0.866f + dir.y * 0.5f, -dir.x * 0.5f + dir.y * 0.866f };
	self.line_segment(origin, tip, stroke);
	self.line_segment(tip, tip - l * tip_length, stroke);
	self.line_segment(tip, tip - r * tip_length, stroke);
}

<*
 Paint a texture (an image) at the given rect.

 `uv` should normally be the rect from (0,0) to (1,1) unless you want to crop or flip the image.
 `tint` is a color multiplier. Use `color32::WHITE` if you don't want to tint the image.

 Usually it is easier to use `Image.paint_at` instead.
*>
fn void Painter.image(&self, TextureId texture_id, Rect rect, Rect uv, Color32 tint)
	=> self.add(shape::image(texture_id, rect, uv, tint, self.ctx.frame_alloc));

<* Will wrap text at the given width `wrap_width` and line break at `\n` (frame allocated). Paint the results with `galley`. *>
fn Galley* Painter.layout(&self, String text, FontId font_id, Color32 color, float wrap_width)
	=> self.ctx.layout(text, font_id, color, wrap_width);
<* Lay out text without wrapping; will line break at `\n` (frame allocated). Paint the results with `galley`. *>
fn Galley* Painter.layout_no_wrap(&self, String text, FontId font_id, Color32 color)
	=> self.ctx.layout_no_wrap(text, font_id, color);

<*
 Paint text that has already been laid out in a Galley, with its top-left at `pos`.

 You can create the Galley with `layout` or `layout_job`.

 Any uncolored parts of the Galley (using `color32::PLACEHOLDER`) will be replaced with the given fallback color.
 Any non-placeholder color in the galley takes precedence over this fallback color.
*>
fn void Painter.galley(&self, Pos2 pos, Galley* galley, Color32 fallback_color)
{
	if (galley.is_empty()) return;
	self.add(shape::galley(pos, galley, fallback_color));
}
<*
 Paint text that has already been laid out in a Galley (create it with `layout`). All text color in the Galley will
 be replaced with the given color.
*>
fn void Painter.galley_with_override_text_color(&self, Pos2 pos, Galley* galley, Color32 color)
{
	if (galley.is_empty()) return;
	self.add(shape::galley_with_override_text_color(pos, galley, color));
}

<*
 Lay out and paint some text, anchored at `pos`. To center the text at the given position, use
 `emath::CENTER_CENTER`.

 To find out the size of text before painting it, use `layout` or `layout_no_wrap`.

 Returns where the text ended up.
*>
fn Rect Painter.text(&self, Pos2 pos, Align2 anchor, String text, FontId font_id, Color32 color)
{
	Galley* g = self.layout_no_wrap(text, font_id, color);
	Rect rect = anchor.anchor_size(pos, g.size());
	self.galley(rect.min - g.rect.min, g, color);
	return rect;
}

<* Paint an error message, for debugging. Rust: `Painter::error`. *>
fn Rect Painter.error(&self, Pos2 pos, String text)
{
	Color32 color = self.ctx.style.visuals.error_fg_color;
	return self.debug_text(pos, emath::LEFT_TOP, color, string::tformat("🔥 %s", text));
}

<* Paint a rectangle with a faint fill, an outline and a label, for debugging. Rust: `Painter::debug_rect`. *>
fn void Painter.debug_rect(&self, Rect rect, Color32 color, String text)
{
	self.rect(rect, epaint::CORNER_RADIUS_ZERO, color.additive().linear_multiply(0.015f), { 1.0f, color }, OUTSIDE);
	self.text(rect.min, emath::LEFT_TOP, text, font_id::monospace(12.0f), color);
}

<* Paint text on a contrasting background, for debugging; returns the background rect. Rust: `Painter::debug_text`. *>
fn Rect Painter.debug_text(&self, Pos2 pos, Align2 anchor, Color32 color, String text)
{
	Galley* galley = self.layout_no_wrap(text, font_id::monospace(12.0f), color);
	Rect rect = anchor.anchor_size(pos, galley.size());
	Rect frame_rect = rect.expand(2.0f);
	bool is_text_bright = color.is_additive() || color.to_rgba().intensity() > 0.5f;
	Color32 bg_color = is_text_bright ? color32::from_black_alpha(150) : color32::from_white_alpha(150);
	self.add(shape::rect_filled(frame_rect, epaint::CORNER_RADIUS_ZERO, bg_color));
	self.galley(rect.min, galley, color);
	return frame_rect;
}

<* Lay out this text layout job in a galley (frame allocated). Paint the results with `galley`. Rust: `Painter::layout_job`. *>
fn Galley* Painter.layout_job(&self, LayoutJob job) => self.ctx.layout_job(job);

<* Constructors of `Painter` (Rust: `Painter::...`). *>
module egui::painter;
import egui, emath;

<* Create a painter to a specific layer within a certain clip rectangle. Rust: `Painter::new`. *>
fn Painter new(Context* ctx, LayerId layer_id, Rect clip_rect) => { ctx, layer_id, clip_rect, 1.0f, false };
