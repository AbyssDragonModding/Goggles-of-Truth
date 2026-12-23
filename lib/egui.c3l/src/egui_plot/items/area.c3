<*
 Images, spans, filled areas and heatmaps (egui_plot/src/items/plot_image.rs, span.rs, filled_area.rs, heatmap.rs).
*>
module egui_plot;
import egui, emath, ecolor, epaint, std::math @norecurse, std::collections::list;

// ---------------------------------------------------------------------------
// PlotImage

<* An image in the plot. Rust: `PlotImage`. *>
struct PlotImage (PlotItem)
{
	PlotItemBase base_;  // name, id, highlight, hover
	PlotPoint position;  // center of the image
	TextureId texture_id;  // the texture
	Rect uv_;  // texture coordinates (default 0..1)
	Vec2 size;  // size in plot units
	double rotation;  // counter-clockwise rotation in radians, around the center
	Color32 bg_fill_;  // background (default TRANSPARENT)
	Color32 tint_;  // multiplied into the texture (default WHITE)
}

<* Select the UV range. Default is (0,0) in the top-left, (1,1) bottom right. Rust: `PlotImage::uv`. *>
fn PlotImage PlotImage.uv(self, Rect uv) { self.uv_ = uv; return self; }
<* A solid color to put behind the image. Useful for transparent images. Rust: `PlotImage::bg_fill`. *>
fn PlotImage PlotImage.bg_fill(self, Color32 bg_fill) { self.bg_fill_ = bg_fill; return self; }
<* Multiply the image color with this. Default is WHITE (no tint). Rust: `PlotImage::tint`. *>
fn PlotImage PlotImage.tint(self, Color32 tint) { self.tint_ = tint; return self; }
<* Rotate the image counter-clockwise around its center by an angle in radians. Rust: `PlotImage::rotate`. *>
fn PlotImage PlotImage.rotate(self, double angle) { self.rotation = angle; return self; }
<*
 Name of this plot item. It shows up in the plot legend, if legends are turned on.

 Setting the name here does not change the item's id, so you can change the name between frames without losing
 the item's state. Make sure the name passed to `plot_image::new` is unique and stable for each item, or set
 unique and stable ids with `PlotImage.id`. Rust: `PlotImage::name`.
*>
fn PlotImage PlotImage.name(self, String name) { self.base_.name = name; return self; }
<*
 Highlight this plot item, typically by scaling it up. If false, the item may still be highlighted via user
 interaction. Rust: `PlotImage::highlight`.
*>
fn PlotImage PlotImage.highlight(self, bool highlight) { self.base_.highlight = highlight; return self; }
<* Allow hovering this item in the plot. Default: true. Rust: `PlotImage::allow_hover`. *>
fn PlotImage PlotImage.allow_hover(self, bool hovering) { self.base_.allow_hover = hovering; return self; }
<*
 Set the id of this plot item from any hashable source. It only has to be unique within the plot. By default
 it is derived from the name passed to `plot_image::new`. Rust: `PlotImage::id`.
*>
macro PlotImage PlotImage.id(self, source) { self.base_.id = item_id::new(source); return self; }

<* Rust: `PlotItem::shapes` for `PlotImage` (Rust paints with `egui::paint_texture_at`). *>
fn void PlotImage.shapes(&self, Ui* ui, PlotTransform* transform, List{Shape}* shapes) @dynamic
{
	PlotPoint half_size = (PlotPoint)self.size * 0.5;
	PlotPoint left_top = self.position - half_size;
	PlotPoint right_bottom = self.position + half_size;
	Rect r = rect::from_two_pos(transform.position_from_point(left_top), transform.position_from_point(right_bottom));
	Rot2 rot = rot2::from_angle(-(float)self.rotation);
	Pos2 center = r.center();
	Pos2[4] corners = { r.left_top(), r.right_top(), r.left_bottom(), r.right_bottom() };
	foreach (&c : corners) *c = center + rot * (*c - center);
	Allocator a = ui.ctx.frame_allocator();
	if (!self.bg_fill_.same_as(color32::TRANSPARENT))
	{
		Pos2[] poly = alloc::alloc_array(a, Pos2, 4);
		poly[0] = corners[0];
		poly[1] = corners[1];
		poly[2] = corners[3];
		poly[3] = corners[2];
		shapes.push(shape::convex_polygon(poly, self.bg_fill_, epaint::STROKE_NONE));
	}
	Mesh m = mesh::with_texture(a, self.texture_id);
	m.add_triangle(0, 1, 2);
	m.add_triangle(2, 1, 3);
	m.vertices.push({ corners[0], self.uv_.left_top(), self.tint_ });
	m.vertices.push({ corners[1], self.uv_.right_top(), self.tint_ });
	m.vertices.push({ corners[2], self.uv_.left_bottom(), self.tint_ });
	m.vertices.push({ corners[3], self.uv_.right_bottom(), self.tint_ });
	shapes.push(shape::mesh(m));
	if (self.base_.highlight)
	{
		Pos2[] outline = alloc::alloc_array(a, Pos2, 4);
		outline[0] = corners[3];
		outline[1] = corners[1];
		outline[2] = corners[0];
		outline[3] = corners[2];
		shapes.push(shape::closed_line(outline, { 1.0f, ui.style.visuals.strong_text_color() }));
	}
}
<* Rust: `PlotItem::initialize` for `PlotImage`. *>
fn void PlotImage.initialize(&self, double x_min, double x_max) @dynamic {}
<* Rust: `PlotItem::color` for `PlotImage` (none). *>
fn Color32 PlotImage.item_color(&self) @dynamic => color32::TRANSPARENT;
<* Rust: `PlotItem::base` for `PlotImage`. *>
fn PlotItemBase* PlotImage.base(&self) @dynamic => &self.base_;
<* Rust: `PlotItem::geometry` for `PlotImage` (none). *>
fn PlotGeometry PlotImage.geometry(&self) @dynamic => { .kind = NONE };
<* Rust: `PlotItem::bounds` for `PlotImage` (unrotated). *>
fn PlotBounds PlotImage.bounds(&self) @dynamic
{
	PlotBounds b = NOTHING;
	// Rust computes these in f32.
	b.extend_with((PlotPoint)(self.position.to_vec2() - self.size / 2.0f));
	b.extend_with((PlotPoint)(self.position.to_vec2() + self.size / 2.0f));
	return b;
}
<* Rust: `PlotItem::find_closest` for `PlotImage` (no geometry). *>
fn ClosestElem? PlotImage.find_closest(&self, Pos2 point, PlotTransform* transform) @dynamic => NO_ELEMENT~;
<* Rust: `PlotItem::on_hover` for `PlotImage`. *>
fn void PlotImage.on_hover(&self, Response* r, ClosestElem elem, List{Shape}* shapes, List{Cursor}* cursors, PlotConfig* plot,
                           LabelFormatter* label_formatter) @dynamic {}

// ---------------------------------------------------------------------------
// Span

<*
 Padding between the label of a span and both the edge of the view and the span borders. For example, for a
 horizontal span, this is the padding between the top of the span label and the top edge of the plot view, but
 also the margin between the left/right edges of the span and the span label. Rust: `LABEL_PADDING`.
*>
const float SPAN_LABEL_PADDING @private = 4.0f;

<*
 A span covering a range on either axis: a filled band across the plot between two values on one axis, with its
 name as label. Rust: `Span`.
*>
struct Span (PlotItem)
{
	PlotItemBase base_;  // name, id, highlight, hover
	Axis axis_;  // X: vertical band between two x values; Y: horizontal band
	double[2] range_;  // `{ start, end }` (any order)
	Color32 fill_;  // fill (TRANSPARENT: automatic)
	Stroke border_stroke;  // the two border lines
	LineStyle border_style_;  // style of the border lines
	Align2 label_align_;  // where the name goes in the band
}

<*
 Select which axis the span applies to. This also sets the label alignment. If you want a different label
 alignment, call `label_align` after this call. Rust: `Span::axis`.
*>
fn Span Span.axis(self, Axis axis)
{
	self.axis_ = axis;
	self.label_align_ = axis == X ? emath::CENTER_TOP : emath::LEFT_CENTER;
	return self;
}
<* Set the range. Rust: `Span::range`. *>
fn Span Span.range(self, double start, double end) { self.range_ = { start, end }; return self; }
<* Set the background fill color of the span. Rust: `Span::fill`. *>
fn Span Span.fill(self, Color32 color) { self.fill_ = color; return self; }
<* Set the stroke used for both span borders. Rust: `Span::border`. *>
fn Span Span.border(self, Stroke stroke) { self.border_stroke = stroke; return self; }
<* Convenience for updating the span border width. Rust: `Span::border_width`. *>
fn Span Span.border_width(self, float width) { self.border_stroke.width = width; return self; }
<* Convenience for updating the span border color. Rust: `Span::border_color`. *>
fn Span Span.border_color(self, Color32 color) { self.border_stroke.color = color; return self; }
<* Set the style of the span borders. Defaults to solid (`line_style::SOLID`). Rust: `Span::border_style`. *>
fn Span Span.border_style(self, LineStyle style) { self.border_style_ = style; return self; }
<*
 Set the label alignment within the span. Call this after any calls to `axis`, as that would overwrite the
 label alignment. Rust: `Span::label_align`.
*>
fn Span Span.label_align(self, Align2 align) { self.label_align_ = align; return self; }
<* Name in the legend and label. Rust: `Span::name`. *>
fn Span Span.name(self, String name) { self.base_.name = name; return self; }
<* Highlight the item. Rust: `Span::highlight`. *>
fn Span Span.highlight(self, bool highlight) { self.base_.highlight = highlight; return self; }
<* Allow hovering. Rust: `Span::allow_hover`. *>
fn Span Span.allow_hover(self, bool hovering) { self.base_.allow_hover = hovering; return self; }
<* Set the id from any hashable source. Rust: `Span::id`. *>
macro Span Span.id(self, source) { self.base_.id = item_id::new(source); return self; }

<* The fill color. Rust: `Span::fill_color` (crate-private). *>
fn Color32 Span.fill_color(&self) => self.fill_;
<* The border color. Rust: `Span::border_color_value` (crate-private). *>
fn Color32 Span.border_color_value(&self) => self.border_stroke.color;

<* Draw a border line at `value`. Rust: `Span::draw_border`. *>
fn void Span.draw_border(&self, Allocator allocator, double value, Stroke stroke, PlotTransform* transform, List{Shape}* shapes)
{
	if (stroke.color.same_as(color32::TRANSPARENT) || stroke.width <= 0.0f || !is_finite_f64(value)) return;
	Pos2[] line = alloc::alloc_array(allocator, Pos2, 2);
	PlotBounds b = transform.bounds_;
	if (self.axis_ == X)
	{
		line[0] = transform.position_from_point({ value, b.min_.y });
		line[1] = transform.position_from_point({ value, b.max_.y });
	}
	else
	{
		line[0] = transform.position_from_point({ b.min_.x, value });
		line[1] = transform.position_from_point({ b.max_.x, value });
	}
	self.border_style_.style_line(line, path_stroke::from_stroke(stroke), false, shapes);
}

<* Draw the name inside the visible part of the band. Rust: `Span::draw_name`. *>
fn void Span.draw_name(&self, Ui* ui, PlotTransform* transform, List{Shape}* shapes, Rect span_rect)
{
	Rect visible_rect = span_rect.intersect(transform.frame_);
	float available = math::max((self.axis_ == X ? visible_rect.width() : visible_rect.height()) - 2.0f * SPAN_LABEL_PADDING, 0.0f);
	if (available <= 0.0f) return;
	FontId font_id = ui.style.text_style_font(BODY);
	Color32 text_color = ui.style.visuals.text_color();
	String name = find_name_candidate(self.base_.name, available, &ui.painter, font_id);
	if (name.len == 0) return;
	Galley* galley = ui.painter.layout_no_wrap(name, font_id, text_color);
	Vec2 gs = galley.size();
	float width = self.axis_ == X ? gs.x : gs.y;
	float height = self.axis_ == X ? gs.y : gs.x;
	float x;
	switch (self.label_align_.x)
	{
		case MIN: x = visible_rect.left() + SPAN_LABEL_PADDING;
		case CENTER: x = visible_rect.center().x - width / 2.0f;
		case MAX: x = visible_rect.right() - SPAN_LABEL_PADDING - width;
	}
	float y;
	switch (self.label_align_.y)
	{
		case MIN: y = visible_rect.top() + SPAN_LABEL_PADDING;
		case CENTER: y = visible_rect.center().y - height / 2.0f;
		case MAX: y = visible_rect.bottom() - SPAN_LABEL_PADDING - height;
	}
	Pos2 center = { x + width / 2.0f, y + height / 2.0f };
	float angle = self.axis_ == X ? 0.0f : -(float)math::PI / 2.0f;
	shapes.push(rotated_text(center - gs / 2.0f, galley, text_color, angle, center));
}

<* Rust: `PlotItem::shapes` for `Span`. *>
fn void Span.shapes(&self, Ui* ui, PlotTransform* transform, List{Shape}* shapes) @dynamic
{
	PlotBounds b = transform.bounds_;
	double[2] plot_bounds = self.axis_ == X ? b.range_x() : b.range_y();
	double range_min = math::min(self.range_[0], self.range_[1]);
	double range_max = math::max(self.range_[0], self.range_[1]);
	if (range_max < plot_bounds[0] || range_min > plot_bounds[1]) return;
	Stroke stroke = self.border_stroke;
	Color32 fill = self.fill_;
	if (self.base_.highlight) highlighted_color(&stroke, &fill);
	double lo = math::max(range_min, plot_bounds[0]);
	double hi = math::min(range_max, plot_bounds[1]);
	Rect span_rect = self.axis_ == X ? transform.rect_from_values({ lo, b.min_.y }, { hi, b.max_.y })
	                                 : transform.rect_from_values({ b.min_.x, lo }, { b.max_.x, hi });
	if (!fill.same_as(color32::TRANSPARENT) && span_rect.is_positive())
	{
		shapes.push(shape::rect_filled(span_rect, corner_radius::ZERO, fill));
	}
	Allocator a = ui.ctx.frame_allocator();
	if (plot_bounds[0] <= range_min && range_min <= plot_bounds[1]) self.draw_border(a, range_min, stroke, transform, shapes);
	if (plot_bounds[0] <= range_max && range_max <= plot_bounds[1]) self.draw_border(a, range_max, stroke, transform, shapes);
	self.draw_name(ui, transform, shapes, span_rect);
}
<* Rust: `PlotItem::initialize` for `Span`. *>
fn void Span.initialize(&self, double x_min, double x_max) @dynamic {}
<* Rust: `PlotItem::color` for `Span`: the fill, or the border color without fill. *>
fn Color32 Span.item_color(&self) @dynamic => self.fill_.same_as(color32::TRANSPARENT) ? self.border_stroke.color : self.fill_;
<* Rust: `PlotItem::base` for `Span`. *>
fn PlotItemBase* Span.base(&self) @dynamic => &self.base_;
<* Rust: `PlotItem::geometry` for `Span` (none). *>
fn PlotGeometry Span.geometry(&self) @dynamic => { .kind = NONE };
<* Rust: `PlotItem::bounds` for `Span` (none: does not affect auto bounds). *>
fn PlotBounds Span.bounds(&self) @dynamic => NOTHING;
<* Rust: `PlotItem::find_closest` for `Span` (no geometry). *>
fn ClosestElem? Span.find_closest(&self, Pos2 point, PlotTransform* transform) @dynamic => NO_ELEMENT~;
<* Rust: `PlotItem::on_hover` for `Span`. *>
fn void Span.on_hover(&self, Response* r, ClosestElem elem, List{Shape}* shapes, List{Cursor}* cursors, PlotConfig* plot,
                      LabelFormatter* label_formatter) @dynamic {}

// ---------------------------------------------------------------------------
// FilledArea

<*
 A filled area between two lines. Takes x-coordinates and corresponding `ys_min` and `ys_max` values, and fills
 the area between them. Useful for visualizing confidence intervals, ranges, and uncertainty bands.
 Rust: `FilledArea`.
*>
struct FilledArea (PlotItem)
{
	PlotItemBase base_;  // name, id, highlight, hover
	<* Lower boundary line (`x`, `y_min` pairs). *>
	PlotPoint[] lower_line;
	<* Upper boundary line (`x`, `y_max` pairs). *>
	PlotPoint[] upper_line;
	<* Fill color for the area (default gray at alpha 0.05). *>
	Color32 fill_color_;
	bool has_stroke;  // draw the two lines with `stroke_`
	<* Optional stroke for the boundaries (set if `has_stroke`). *>
	Stroke stroke_;
}

<* Set the fill color for the area. Rust: `FilledArea::fill_color`. *>
fn FilledArea FilledArea.fill_color(self, Color32 color) { self.fill_color_ = color; return self; }
<* Add a stroke around the boundaries of the filled area. Rust: `FilledArea::stroke`. *>
fn FilledArea FilledArea.stroke(self, Stroke stroke) { self.has_stroke = true; self.stroke_ = stroke; return self; }
<* Name of this plot item. It shows up in the plot legend, if legends are turned on. Rust: `FilledArea::name`. *>
fn FilledArea FilledArea.name(self, String name) { self.base_.name = name; return self; }
<* Highlight this plot item. Rust: `FilledArea::highlight`. *>
fn FilledArea FilledArea.highlight(self, bool highlight) { self.base_.highlight = highlight; return self; }
<* Allow hovering this item in the plot. Default: true. Rust: `FilledArea::allow_hover`. *>
fn FilledArea FilledArea.allow_hover(self, bool hovering) { self.base_.allow_hover = hovering; return self; }
<* Set the id of this plot item from any hashable source. It only has to be unique within the plot. Rust: `FilledArea::id`. *>
macro FilledArea FilledArea.id(self, source) { self.base_.id = item_id::new(source); return self; }

<* Rust: `PlotItem::shapes` for `FilledArea`. *>
fn void FilledArea.shapes(&self, Ui* ui, PlotTransform* transform, List{Shape}* shapes) @dynamic
{
	sz n = self.lower_line.len;
	if (n == 0) return;
	Allocator a = ui.ctx.frame_allocator();
	Mesh m = mesh::new(a);
	m.reserve_triangles((n - 1) * 2);
	m.reserve_vertices(n * 2);
	foreach (p : self.upper_line) m.colored_vertex(transform.position_from_point(p), self.fill_color_);
	foreach (p : self.lower_line) m.colored_vertex(transform.position_from_point(p), self.fill_color_);
	for (uint i = 0; i + 1 < (uint)n; i++)
	{
		m.add_triangle(i, (uint)n + i, i + 1);
		m.add_triangle((uint)n + i, (uint)n + i + 1, i + 1);
	}
	shapes.push(shape::mesh(m));
	if (self.has_stroke)
	{
		Pos2[] upper = alloc::alloc_array(a, Pos2, self.upper_line.len);
		foreach (i, p : self.upper_line) upper[i] = transform.position_from_point(p);
		shapes.push(shape::line(upper, self.stroke_));
		Pos2[] lower = alloc::alloc_array(a, Pos2, n);
		foreach (i, p : self.lower_line) lower[i] = transform.position_from_point(p);
		shapes.push(shape::line(lower, self.stroke_));
	}
}
<* Rust: `PlotItem::initialize` for `FilledArea`. *>
fn void FilledArea.initialize(&self, double x_min, double x_max) @dynamic {}
<* Rust: `PlotItem::color` for `FilledArea`. *>
fn Color32 FilledArea.item_color(&self) @dynamic => self.fill_color_;
<* Rust: `PlotItem::base` for `FilledArea`. *>
fn PlotItemBase* FilledArea.base(&self) @dynamic => &self.base_;
<* Rust: `PlotItem::geometry` for `FilledArea` (none). *>
fn PlotGeometry FilledArea.geometry(&self) @dynamic => { .kind = NONE };
<* Rust: `PlotItem::bounds` for `FilledArea`. *>
fn PlotBounds FilledArea.bounds(&self) @dynamic
{
	PlotBounds b = NOTHING;
	foreach (p : self.lower_line) b.extend_with(p);
	foreach (p : self.upper_line) b.extend_with(p);
	return b;
}
<* Rust: `PlotItem::find_closest` for `FilledArea` (no geometry). *>
fn ClosestElem? FilledArea.find_closest(&self, Pos2 point, PlotTransform* transform) @dynamic => NO_ELEMENT~;
<* Rust: `PlotItem::on_hover` for `FilledArea`. *>
fn void FilledArea.on_hover(&self, Response* r, ClosestElem elem, List{Shape}* shapes, List{Cursor}* cursors, PlotConfig* plot,
                            LabelFormatter* label_formatter) @dynamic {}

// ---------------------------------------------------------------------------
// Heatmap

<* Default number of palette colors. Rust: `heatmap::DEFAULT_RESOLUTION`. *>
const usz HEATMAP_DEFAULT_RESOLUTION = 128;

<* Formats a heatmap value label (return a `tmem` string). Rust: `Fn(f64) -> String`. *>
alias HeatmapFormatterFn = fn String(double v, void* user);
<* Maps a heatmap value to a color. Rust: `Fn(f64) -> Color32`. *>
alias HeatmapMappingFn = fn Color32(double v, void* user);

<* Default label: one decimal. *>
fn String heatmap_default_formatter(double v, void* user) @private => string::tformat("%.1f", v);

<*
 A heatmap: a grid of colored tiles with value labels, row 0 at the bottom. Rust: `Heatmap`. The name and
 highlight state live in the base (Rust duplicates them in the heatmap).
*>
struct Heatmap (PlotItem)
{
	PlotItemBase base_;  // name, id, highlight, hover
	<* Occupied space in absolute plot coordinates: the bottom-left corner. *>
	PlotPoint pos;
	<* Values to plot, row-major (`rows * cols`). *>
	double[] values;
	<* Number of columns in the heatmap. *>
	usz cols;
	<* Number of rows in the heatmap. *>
	usz rows;
	<* Minimum value in the colormap. Everything smaller is mapped to the first palette color. *>
	double min_;
	<* Maximum value in the colormap. Everything greater is mapped to the last palette color. *>
	double max_;
	<* Formatter for the labels on the tiles. *>
	HeatmapFormatterFn formatter_;
	void* formatter_user;
	<* Custom mapping of values to color (optional). *>
	HeatmapMappingFn custom_mapping_;
	void* custom_mapping_user;
	<* Show labels on the tiles (default true). *>
	bool show_labels_;
	<* Resolution of the color palette. *>
	usz resolution_;
	<* Possible colors, sorted by index. *>
	Color32[] palette_;
	<* Size of one tile in plot coordinates (default 1x1). *>
	Vec2 tile_size_;
	Allocator allocator;  // where `values` and the palette live
}

<* `resolution` colors interpolated between `base_colors`. Rust: `Heatmap::linear_gradient_from_base_colors`. *>
fn Color32[] linear_gradient_from_base_colors(Allocator allocator, Color32[] base_colors, usz resolution) @private
{
	Color32[] out = alloc::alloc_array(allocator, Color32, (sz)resolution);
	foreach (&c : out) *c = color32::TRANSPARENT;
	if (base_colors.len == 0 || resolution == 0) return out;
	if (base_colors.len == 1 || resolution == 1)
	{
		foreach (&c : out) *c = base_colors[0];
		return out;
	}
	foreach (i, &color : out)
	{
		double i_rel = (double)i / (double)(resolution - 1);
		if (i_rel == 1.0)
		{
			*color = base_colors[^1];
			continue;
		}
		double base_index_float = i_rel * (double)(base_colors.len - 1);
		usz base_index = (usz)base_index_float;
		Color32 s = base_colors[base_index];
		Color32 e = base_colors[base_index + 1];
		double level = base_index_float - (double)base_index;
		double[<3>] sv = (double[<3>])s.rgb;
		double[<3>] ev = (double[<3>])e.rgb;
		char[<3>] rgb = (char[<3>])math::round(sv + (ev - sv) * level);
		*color = color32::from_rgb(rgb.r, rgb.g, rgb.b);
	}
	return out;
}

<*
 Set the resolution of the color palette (recomputes the default palette). Higher resolution means smoother
 color transitions. Default is 128. Rust: `Heatmap::resolution`.
*>
fn Heatmap Heatmap.resolution(self, usz resolution)
{
	self.resolution_ = resolution;
	self.palette_ = linear_gradient_from_base_colors(self.allocator, &BASE_COLORS, resolution);
	return self;
}
<* Set the color palette by specifying base colors from low to high. Rust: `Heatmap::palette`. *>
fn Heatmap Heatmap.palette(self, Color32[] base_colors)
{
	self.palette_ = linear_gradient_from_base_colors(self.allocator, base_colors, self.resolution_);
	return self;
}
<*
 Specify a custom range of values to map onto the color palette (default: data min and max).
 `min` and everything smaller will be the first color on the palette; `max` and everything greater will be the
 last color on the palette. Rust: `Heatmap::range`.
 @require min < max : "min must be smaller than max"
*>
fn Heatmap Heatmap.range(self, double min, double max) { self.min_ = min; self.max_ = max; return self; }
<* Add a custom way to format an element. Can be used to display a set number of decimals or custom labels. Rust: `Heatmap::formatter`. *>
fn Heatmap Heatmap.formatter(self, HeatmapFormatterFn formatter, void* user = null) { self.formatter_ = formatter; self.formatter_user = user; return self; }
<* Add a custom way to map values to a color (instead of the palette). Rust: `Heatmap::custom_mapping`. *>
fn Heatmap Heatmap.custom_mapping(self, HeatmapMappingFn mapping, void* user = null) { self.custom_mapping_ = mapping; self.custom_mapping_user = user; return self; }
<* Show labels for each tile in the heatmap. Defaults to true. Rust: `Heatmap::show_labels`. *>
fn Heatmap Heatmap.show_labels(self, bool en) { self.show_labels_ = en; return self; }
<* Place the lower left corner of the heatmap at `pos`. Default is (0.0, 0.0). Rust: `Heatmap::at`. *>
fn Heatmap Heatmap.at(self, PlotPoint pos) { self.pos = pos; return self; }
<*
 Name of this heatmap. It shows up in the plot legend, if legends are turned on. Multiple heatmaps may share
 the same name, in which case they will also share an entry in the legend. Rust: `Heatmap::name`.
*>
fn Heatmap Heatmap.name(self, String name) { self.base_.name = name; return self; }
<* Manually set the width and height of the tiles in plot coordinate space. Rust: `Heatmap::tile_size`. *>
fn Heatmap Heatmap.tile_size(self, float x, float y) { self.tile_size_ = { x, y }; return self; }
<* Set the size of the whole heatmap in plot coordinate space. Adjusts the tile size accordingly. Rust: `Heatmap::size`. *>
fn Heatmap Heatmap.size(self, float x, float y) { self.tile_size_ = { x / (float)self.cols, y / (float)self.rows }; return self; }
<* Highlight all plot elements. Rust: `Heatmap::highlight`. *>
fn Heatmap Heatmap.highlight(self, bool highlight) { self.base_.highlight = highlight; return self; }
<* Allow hovering. *>
fn Heatmap Heatmap.allow_hover(self, bool hovering) { self.base_.allow_hover = hovering; return self; }
<* Set the id from any hashable source. *>
macro Heatmap Heatmap.id(self, source) { self.base_.id = item_id::new(source); return self; }

<* Screen rectangle of tile `index`. *>
fn Rect Heatmap.tile_rect(&self, PlotTransform* transform, sz index)
{
	PlotPoint tile = { (double)(index % (sz)self.cols), (double)(index / (sz)self.cols) };
	PlotPoint tile_size = (PlotPoint)self.tile_size_;
	return transform.rect_from_values(self.pos + tile_size * tile, self.pos + tile_size * (tile + 1.0));
}

<* Rect, color and label of tile `index`. Rust: `Heatmap::tile_view_info`. *>
fn Rect Heatmap.tile_view_info(&self, Ui* ui, PlotTransform* transform, sz index, Color32* color_out, Shape* text_out)
{
	double v = self.values[index];
	Color32 fill_color;
	if (self.custom_mapping_)
	{
		fill_color = self.custom_mapping_(v, self.custom_mapping_user);
	}
	else if (self.palette_.len > 0)
	{
		double v_rel = (v - self.min_) / (self.max_ - self.min_);
		double idx = math::round(v_rel * (double)(self.palette_.len - 1));
		usz i = idx > 0 ? (usz)idx : 0;
		if (i >= self.palette_.len) i = self.palette_.len - 1;
		fill_color = self.palette_[i];
	}
	if (self.base_.highlight)
	{
		Rgba fill = fill_color.to_rgba();
		fill_color = fill.to_opaque().multiply(math::min(2.0f * fill.a, 1.0f)).to_color32();
	}
	Rect tile_rect = self.tile_rect(transform, index);
	String text = self.formatter_ ? self.formatter_(v, self.formatter_user) : heatmap_default_formatter(v, null);
	float luminance = 0.2126f * (float)fill_color.r + 0.7151f * (float)fill_color.g + 0.0721f * (float)fill_color.b;
	Color32 inverted = luminance < 140.0f ? color32::WHITE : color32::BLACK;
	Galley* galley = ui.painter.layout_no_wrap(text, ui.style.text_style_font(MONOSPACE), inverted);
	*text_out = shape::galley(tile_rect.center() - galley.size() / 2.0f, galley, color32::WHITE);
	*color_out = fill_color;
	return tile_rect;
}

<* Rust: `PlotItem::shapes` for `Heatmap`. *>
fn void Heatmap.shapes(&self, Ui* ui, PlotTransform* transform, List{Shape}* shapes) @dynamic
{
	if (self.values.len == 0) return;
	Mesh m = mesh::new(ui.ctx.frame_allocator());
	List{Shape} labels;
	labels.init(tmem);
	for (sz i = 0; i < self.values.len; i++)
	{
		Color32 color;
		Shape text;
		Rect r = self.tile_view_info(ui, transform, i, &color, &text);
		m.add_colored_rect(r, color);
		if (self.show_labels_) labels.push(text);
	}
	shapes.push(shape::mesh(m));
	foreach (l : labels) shapes.push(l);
}
<* Rust: `PlotItem::initialize` for `Heatmap`. *>
fn void Heatmap.initialize(&self, double x_min, double x_max) @dynamic {}
<* Rust: `PlotItem::color` for `Heatmap` (none). *>
fn Color32 Heatmap.item_color(&self) @dynamic => color32::TRANSPARENT;
<* Rust: `PlotItem::base` for `Heatmap`. *>
fn PlotItemBase* Heatmap.base(&self) @dynamic => &self.base_;
<* Rust: `PlotItem::geometry` for `Heatmap` (rects). *>
fn PlotGeometry Heatmap.geometry(&self) @dynamic => { .kind = RECTS };
<* Rust: `PlotItem::bounds` for `Heatmap`. *>
fn PlotBounds Heatmap.bounds(&self) @dynamic
	=> { self.pos, self.pos + (PlotPoint)self.tile_size_ * (PlotPoint){ (double)self.cols, (double)self.rows } };
<* Rust: `PlotItem::find_closest` for `Heatmap`: the nearest tile. *>
fn ClosestElem? Heatmap.find_closest(&self, Pos2 point, PlotTransform* transform) @dynamic
{
	if (self.values.len == 0) return NO_ELEMENT~;
	ClosestElem best = { 0, float::inf };
	for (sz i = 0; i < self.values.len; i++)
	{
		float d = self.tile_rect(transform, i).distance_sq_to_pos(point);
		if (d < best.dist_sq) best = { i, d };
	}
	return best;
}
<* Rust: `PlotItem::on_hover` for `Heatmap`: repaint the tile and its label on top. *>
fn void Heatmap.on_hover(&self, Response* r, ClosestElem elem, List{Shape}* shapes, List{Cursor}* cursors, PlotConfig* plot,
                         LabelFormatter* label_formatter) @dynamic
{
	if (elem.index >= self.values.len) return;
	Color32 color;
	Shape text;
	Rect rect = self.tile_view_info(plot.ui, plot.transform, elem.index, &color, &text);
	Mesh m = mesh::new(plot.ui.ctx.frame_allocator());
	m.add_colored_rect(rect, color);
	shapes.push(shape::mesh(m));
	if (self.show_labels_) shapes.push(text);
}

<* Constructors of `PlotImage` (Rust: `PlotImage::...`). *>
module egui_plot::plot_image;
import egui_plot, emath, ecolor, epaint;

<* An image centered at `center_position` with `size` in plot units. Rust: `PlotImage::new`. *>
fn PlotImage new(String name, TextureId texture_id, PlotPoint center_position, Vec2 size) => {
	.base_ = plot_item_base::new(name), .position = center_position, .texture_id = texture_id,
	.uv_ = { { 0, 0 }, { 1, 1 } }, .size = size, .tint_ = color32::WHITE,
};

<* Constructors of `Span` (Rust: `Span::...`). *>
module egui_plot::span;
import egui_plot, emath;

<* A new span covering the range `start` to `end`, on the X axis by default (a vertical band). Rust: `Span::new`. *>
fn Span new(String name, double start, double end) => {
	.base_ = plot_item_base::new(name), .axis_ = X, .range_ = { start, end }, .border_stroke = { 1.0f, { 0, 0, 0, 0 } },
	.border_style_ = line_style::SOLID, .label_align_ = emath::CENTER_TOP,
};

<* Constructors of `FilledArea` (Rust: `FilledArea::...`). *>
module egui_plot::filled_area;
import egui_plot, ecolor;

<*
 Create a new filled area between two lines: between `(xs[i], ys_min[i])` and `(xs[i], ys_max[i])`, copied with
 `allocator`. All slices must have the same length. Rust: `FilledArea::new`.

 @param name : "Name of this plot item (shows in legend)."
 @param xs : "X coordinates."
 @param ys_min : "Lower Y values."
 @param ys_max : "Upper Y values."
 @require xs.len == ys_min.len : "xs and ys_min must have the same length"
 @require xs.len == ys_max.len : "xs and ys_max must have the same length"
*>
fn FilledArea new(String name, double[] xs, double[] ys_min, double[] ys_max, Allocator allocator = tmem)
{
	PlotPoint[] lower = alloc::alloc_array(allocator, PlotPoint, (sz)xs.len);
	PlotPoint[] upper = alloc::alloc_array(allocator, PlotPoint, (sz)xs.len);
	foreach (i, x : xs)
	{
		lower[i] = { x, ys_min[i] };
		upper[i] = { x, ys_max[i] };
	}
	return {
		.base_ = plot_item_base::new(name), .lower_line = lower, .upper_line = upper,
		.fill_color_ = color32::from_gray(128).linear_multiply(egui_plot::DEFAULT_FILL_ALPHA),
	};
}

<* Constructors and constants of `Heatmap` (Rust: `Heatmap::...`, `heatmap::DEFAULT_RESOLUTION`). *>
module egui_plot::heatmap;
import egui_plot, emath, std::math @norecurse;

<* Default number of palette colors. Rust: `heatmap::DEFAULT_RESOLUTION`. *>
const usz DEFAULT_RESOLUTION = egui_plot::HEATMAP_DEFAULT_RESOLUTION;

<*
 Create a 2D heatmap of `values`, copied with `allocator`. The number of rows is inferred.

 `values` contains the magnitude of each tile, row by row; `cols` is the number of columns (the length of each
 row). For example, `{ 0.0, 0.1, 0.3, 0.4 }` with `cols` 2 is a row `0.0 0.1` and a row `0.3 0.4`.
 If the parameters are invalid (`cols` is zero, `values` is empty, or its length is not divisible by `cols`),
 an empty heatmap is created. Rust: `Heatmap::new`.
*>
fn Heatmap new(double[] values, usz cols, Allocator allocator = tmem)
{
	Heatmap h = {
		.base_ = plot_item_base::new(""),
		.show_labels_ = true,
		.resolution_ = DEFAULT_RESOLUTION,
		.tile_size_ = { 1, 1 },
		.allocator = allocator,
	};
	h = h.resolution(DEFAULT_RESOLUTION);
	if (cols == 0 || values.len == 0 || values.len % cols != 0) return h;
	double[] copy = alloc::alloc_array(allocator, double, (sz)values.len);
	copy[..] = values[..];
	double min = double::max;
	double max = -double::max;
	foreach (v : values)
	{
		min = math::min(min, v);
		max = math::max(max, v);
	}
	h.values = copy;
	h.cols = cols;
	h.rows = values.len / cols;
	h.min_ = min;
	h.max_ = max;
	return h;
}
