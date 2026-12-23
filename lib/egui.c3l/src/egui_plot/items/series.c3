<*
 A series of values forming a path (egui_plot/src/items/series.rs): `Line`.
*>
module egui_plot;
import egui, emath, ecolor, epaint, std::math @norecurse, std::collections::list;

<* A series of values forming a path. Rust: `Line`. *>
struct Line (PlotItem)
{
	PlotItemBase base_;  // name, id, highlight, hover
	PlotPoints series;  // the points
	Stroke stroke_;  // TRANSPARENT color: picked automatically
	bool has_fill;  // fill down to `fill_`
	float fill_;  // y of the fill's reference line
	float fill_alpha_;  // alpha of the fill (default 0.05)
	GradientFn gradient_color_;  // optional per-point color
	void* gradient_user;  // passed to `gradient_color_`
	bool gradient_fill;  // use the gradient for the fill too
	LineStyle style_;  // solid / dotted / dashed
	bool allow_band_;  // aggregate dense points into a band
}

<* Add a stroke. Rust: `Line::stroke`. *>
fn Line Line.stroke(self, Stroke stroke) { self.stroke_ = stroke; return self; }
<*
 Add an optional gradient color to the stroke using a callback. The callback receives a `PlotPoint` with the
 current X and Y values and should return the `Color32` to use as the stroke color for that point.

 Setting `gradient_fill` to true will use the gradient color callback for the fill area as well when `fill` is
 set. Rust: `Line::gradient_color`.
*>
fn Line Line.gradient_color(self, GradientFn callback, void* user, bool gradient_fill)
{
	self.gradient_color_ = callback;
	self.gradient_user = user;
	self.gradient_fill = gradient_fill;
	return self;
}
<* Stroke width (default 1.5). A high value means the plot thickens. Rust: `Line::width`. *>
fn Line Line.width(self, float width) { self.stroke_.width = width; return self; }
<* Stroke color. Default is TRANSPARENT, which means a color will be auto-assigned. Rust: `Line::color`. *>
fn Line Line.color(self, Color32 color) { self.stroke_.color = color; return self; }
<* Fill the area between this line and a horizontal reference line at `y_reference`. Rust: `Line::fill`. *>
fn Line Line.fill(self, float y_reference) { self.has_fill = true; self.fill_ = y_reference; return self; }
<* Set the fill area's alpha channel. Default is 0.05. Rust: `Line::fill_alpha`. *>
fn Line Line.fill_alpha(self, float alpha) { self.fill_alpha_ = alpha; return self; }
<* Set the line's style. Default is solid (`line_style::SOLID`). Rust: `Line::style`. *>
fn Line Line.style(self, LineStyle style) { self.style_ = style; return self; }
<* Allow aggregating high-resolution points into band shapes (default true). Rust: `Line::allow_band`. *>
fn Line Line.allow_band(self, bool allow_band) { self.allow_band_ = allow_band; return self; }
<*
 Name of this plot item. It shows up in the plot legend, if legends are turned on.

 Setting the name here does not change the item's id, so you can change the name between frames without losing
 the item's state. Make sure the name passed to `line::new` is unique and stable for each item, or set unique
 and stable ids with `Line.id`. Rust: `Line::name`.
*>
fn Line Line.name(self, String name) { self.base_.name = name; return self; }
<*
 Highlight this plot item, typically by scaling it up. If false, the item may still be highlighted via user
 interaction. Rust: `Line::highlight`.
*>
fn Line Line.highlight(self, bool highlight) { self.base_.highlight = highlight; return self; }
<* Allow hovering this item in the plot. Default: true. Rust: `Line::allow_hover`. *>
fn Line Line.allow_hover(self, bool hovering) { self.base_.allow_hover = hovering; return self; }
<*
 Set the id of this plot item from any hashable source. It only has to be unique within the plot. By default
 it is derived from the name passed to `line::new`. Rust: `Line::id`.
*>
macro Line Line.id(self, source) { self.base_.id = item_id::new(source); return self; }

<* Aggregate points less than a pixel apart into bands. Rust: `band_points`. *>
fn BandPoint[] band_points(Pos2[] values_tf, Allocator allocator = tmem) @private
{
	List{BandPoint} out;
	out.init(allocator);
	const float BUCKET_WIDTH = 1.0f;
	foreach (p : values_tf)
	{
		if (out.len() > 0)
		{
			BandPoint* bp = &out[out.len() - 1];
			if (bp.is_finite() && p.is_finite() && bp.x <= p.x && p.x - bp.x <= BUCKET_WIDTH)
			{
				bp.y.min = math::min(bp.y.min, p.y);
				bp.y.max = math::max(bp.y.max, p.y);
				continue;
			}
		}
		out.push({ p.x, { p.y, p.y } });
	}
	BandPoint[] s = out.array_view();
	for (usz i = 1; i < s.len; i++) s[i].x += 0.5f * BUCKET_WIDTH;
	if (s.len > 0 && values_tf.len > 0) s[s.len - 1].x = values_tf[values_tf.len - 1].x;
	return s;
}

<* A gradient callback with the transform to map screen positions back to plot values. *>
struct GradientWrap @private
{
	PlotTransform transform;
	GradientFn callback;
	void* user;
}

<* `ColorMode.UV` callback of gradient lines. *>
fn Color32 gradient_uv(Rect bbox, Pos2 pos, void* user) @private
{
	GradientWrap* w = user;
	return w.callback(w.transform.value_from_position(pos), w.user);
}

<* Does the segment overlap the x range? Rust: `segment_intersects_x_range`. *>
fn bool segment_intersects_x_range(PlotPoint previous, PlotPoint next, double[2] x_range) @private
	=> math::min(previous.x, next.x) <= x_range[1] && x_range[0] <= math::max(previous.x, next.x);

<* The visible runs of the line, in screen coordinates. Rust: `visible_line_runs`. *>
fn Pos2[][] visible_line_runs(PlotPoint[] points, PlotTransform* transform, Rect clip_rect, Allocator allocator = tmem) @private
{
	double clip_min_x = transform.value_from_position(clip_rect.min).x;
	double clip_max_x = transform.value_from_position(clip_rect.max).x;
	double[2] clip_x_range = { math::min(clip_min_x, clip_max_x), math::max(clip_min_x, clip_max_x) };
	List{Pos2[]} runs;
	runs.init(allocator);
	List{Pos2} run;
	run.init(allocator);
	for (usz i = 0; i + 1 < points.len; i++)
	{
		PlotPoint previous = points[i];
		PlotPoint next = points[i + 1];
		if (segment_intersects_x_range(previous, next, clip_x_range))
		{
			Pos2 pp = transform.position_from_point(previous);
			Pos2 np = transform.position_from_point(next);
			if (!clip_rect.intersects(rect::from_two_pos(pp, np)))
			{
				if (run.len() > 0)
				{
					runs.push(run.array_view());
					run = {};
					run.init(allocator);
				}
				continue;
			}
			if (run.len() == 0 || !run[run.len() - 1].eq(pp)) run.push(pp);
			run.push(np);
		}
		else if (run.len() > 0)
		{
			runs.push(run.array_view());
			run = {};
			run.init(allocator);
		}
	}
	if (points.len == 1)
	{
		Pos2 p = transform.position_from_point(points[0]);
		if (clip_rect.contains(p))
		{
			Pos2[] one = alloc::alloc_array(allocator, Pos2, 1);
			one[0] = p;
			runs.push(one);
		}
	}
	else if (run.len() > 0)
	{
		runs.push(run.array_view());
	}
	return runs.array_view();
}

<* The fill color of a point (plain or from the gradient). *>
fn Color32 Line.fill_color_for_point(&self, PlotTransform* transform, Pos2 pos, float fill_alpha, Color32 default_fill)
{
	if (self.gradient_fill && self.gradient_color_)
	{
		return self.gradient_color_(transform.value_from_position(pos), self.gradient_user).to_rgba().to_opaque().multiply(fill_alpha).to_color32();
	}
	return default_fill;
}

<* Rust: `PlotItem::shapes` for `Line`. *>
fn void Line.shapes(&self, Ui* ui, PlotTransform* transform, List{Shape}* shapes) @dynamic
{
	Allocator a = ui.ctx.frame_allocator();
	PathStroke final_stroke = path_stroke::from_stroke(self.stroke_);
	if (self.gradient_color_)
	{
		// Wrap the callback to transpose the screen position to a value the caller can reason about.
		GradientWrap* w = alloc::new(a, GradientWrap);
		*w = { *transform, self.gradient_color_, self.gradient_user };
		final_stroke = path_stroke::new_uv(self.stroke_.width, &gradient_uv, w);
	}
	Pos2[][] line_runs = visible_line_runs(self.series.points(), transform, ui.clip_rect(), a);
	sz n_values = 0;
	foreach (r : line_runs) n_values += r.len;

	// Fill the area between the line and a reference line, if required.
	if (self.has_fill && n_values >= 2)
	{
		float fill_alpha = self.fill_alpha_;
		if (self.base_.highlight) fill_alpha = math::min(2.0f * fill_alpha, 1.0f);
		float y = transform.position_from_point({ 0.0, (double)self.fill_ }).y;
		Color32 default_fill = self.stroke_.color.to_rgba().to_opaque().multiply(fill_alpha).to_color32();
		Mesh m = mesh::new(a);
		m.reserve_triangles((n_values - 1) * 2);
		m.reserve_vertices(n_values * 2 + 20);
		foreach (values_tf : line_runs)
		{
			for (usz i = 0; i + 1 < values_tf.len; i++)
			{
				Pos2 prev = values_tf[i];
				Pos2 next = values_tf[i + 1];
				Color32 fill_color = self.fill_color_for_point(transform, prev, fill_alpha, default_fill);
				uint idx = (uint)m.vertices.len();
				m.colored_vertex(prev, fill_color);
				m.colored_vertex({ prev.x, y }, fill_color);
				float? x = y_intersection(prev, next, y);
				if (try x)
				{
					Pos2 point = { x, y };
					m.colored_vertex(point, self.fill_color_for_point(transform, point, fill_alpha, default_fill));
					m.add_triangle(idx, idx + 1, idx + 2);
					m.add_triangle(idx + 2, idx + 3, idx + 4);
				}
				else
				{
					m.add_triangle(idx, idx + 1, idx + 2);
					m.add_triangle(idx + 1, idx + 2, idx + 3);
				}
			}
			if (values_tf.len > 0)
			{
				Pos2 last = values_tf[values_tf.len - 1];
				Color32 fill_color = self.fill_color_for_point(transform, last, fill_alpha, default_fill);
				m.colored_vertex(last, fill_color);
				m.colored_vertex({ last.x, y }, fill_color);
			}
		}
		if (m.vertices.len() > 0) shapes.push(shape::mesh(m));
	}

	foreach (values_tf : line_runs)
	{
		if (self.allow_band_ && !self.gradient_color_ && self.style_.kind == SOLID && is_monotonic_x(values_tf))
		{
			BandPoint[] bands = band_points(values_tf, a);
			if (1 < bands.len && bands.len < values_tf.len)
			{
				float extra = self.stroke_.width;
				foreach (&p : bands)
				{
					float center = p.y.center();
					float width = p.y.span() + extra;
					if (self.base_.highlight) width *= 2.0f;
					p.y = { center - 0.5f * width, center + 0.5f * width };
				}
				shapes.push(shape::from(band_shape::filled(bands, self.stroke_.color)));
				continue;
			}
		}
		self.style_.style_line(values_tf, final_stroke, self.base_.highlight, shapes);
	}
}

<* Are the x values non-decreasing? *>
fn bool is_monotonic_x(Pos2[] values) @private
{
	for (usz i = 0; i + 1 < values.len; i++) if (values[i].x > values[i + 1].x) return false;
	return true;
}

<* Rust: `PlotItem::find_closest` for `Line`: the nearest segment, reporting its closer endpoint. *>
fn ClosestElem? Line.find_closest(&self, Pos2 point, PlotTransform* transform) @dynamic
{
	PlotPoint[] points = self.series.points();
	if (points.len <= 1) return closest_point(points, point, transform);
	ClosestElem best = { 0, float::inf };
	for (sz i = 0; i + 1 < points.len; i++)
	{
		Pos2 p0 = transform.position_from_point(points[i]);
		Pos2 p1 = transform.position_from_point(points[i + 1]);
		float dist_sq = dist_sq_to_segment(point, { p0, p1 });
		if (dist_sq < best.dist_sq)
		{
			best = { (point - p0).length_sq() <= (point - p1).length_sq() ? i : i + 1, dist_sq };
		}
	}
	return best;
}

<* Rust: `PlotItem::on_hover` for `Line` (the default). *>
fn void Line.on_hover(&self, Response* plot_area_response, ClosestElem elem, List{Shape}* shapes, List{Cursor}* cursors,
                      PlotConfig* plot, LabelFormatter* label_formatter) @dynamic
	=> default_on_hover(self, plot_area_response, elem, shapes, cursors, plot, label_formatter);
<* Rust: `PlotItem::initialize` for `Line`. *>
fn void Line.initialize(&self, double x_min, double x_max) @dynamic => self.series.generate_points(x_min, x_max);
<* Rust: `PlotItem::color` for `Line`. *>
fn Color32 Line.item_color(&self) @dynamic => self.stroke_.color;
<* Rust: `PlotItem::base` for `Line`. *>
fn PlotItemBase* Line.base(&self) @dynamic => &self.base_;
<* Rust: `PlotItem::geometry` for `Line`. *>
fn PlotGeometry Line.geometry(&self) @dynamic => { POINTS, self.series.points() };
<* Rust: `PlotItem::bounds` for `Line`. *>
fn PlotBounds Line.bounds(&self) @dynamic => self.series.bounds();

<* Constructors of `Line` (Rust: `Line::...`). *>
module egui_plot::line;
import egui_plot, egui, emath, ecolor, epaint;

<* A line through `series`, named `name` in the legend. Rust: `Line::new`. *>
fn Line new(String name, PlotPoints series) => {
	.base_ = plot_item_base::new(name),
	.series = series,
	.stroke_ = { 1.5f, { 0, 0, 0, 0 } },   // a stroke of 1.0 (or less) can look bad on low-dpi screens
	.fill_alpha_ = egui_plot::DEFAULT_FILL_ALPHA,
	.style_ = line_style::SOLID,
	.allow_band_ = true,
};
