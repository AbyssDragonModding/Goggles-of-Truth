<*
 The plot item trait and its helpers (egui_plot/src/items/mod.rs, rect_elem.rs).

 Contains items that can be added to a plot at some plot coordinates.

 Items are added with `plot_ui.add(&item)` (kept by reference until the end of the frame) or with the
 Rust-named shortcuts (`plot_ui.line(..)`, `plot_ui.points(..)`, ...) that copy the item into the frame
 allocator and pick an automatic color.
*>
module egui_plot;
import egui, emath, ecolor, epaint, std::math @norecurse, std::collections::list;

<* Data shared by all plot items. Rust: `PlotItemBase`. *>
struct PlotItemBase
{
	String name;  // legend name
	ItemId id;  // identifies the item within its plot
	bool highlight;  // drawn highlighted
	bool allow_hover;  // can be hovered
}

<*
 Container to pass several parameters related to plot visualization through to `PlotItem.on_hover`.
 Rust: `PlotConfig`.
*>
struct PlotConfig
{
	Ui* ui;  // the plot's ui
	PlotTransform* transform;  // the plot transform
	bool show_x;  // show the x value
	bool show_y;  // show the y value
	bool show_crosshair;  // show crosshair rulers
}

<* The kind of a `PlotGeometry`. *>
enum PlotGeometryKind : char
{
	NONE,    // no geometry of single elements (text, image, h/v lines)
	POINTS,  // point values (x-y graphs)
	RECTS,   // rectangles (bars, boxes); the item implements `find_closest` / `on_hover` itself
}

<* Query the points of an item, for closest-element checks. Rust: `PlotGeometry`. *>
struct PlotGeometry
{
	PlotGeometryKind kind;  // which variant
	PlotPoint[] points;  // POINTS
}

<*
 Result of a `PlotItem.find_closest` search: identifies the element of an item nearest to the pointer, for
 immediate use. Rust: `ClosestElem`.
*>
struct ClosestElem
{
	<* Position of the hovered-over value (or bar, box, ...) in the item. *>
	sz index;
	<* Squared distance from the mouse cursor, in points (to compare against other items, which might be nearer). *>
	float dist_sq;
}

<*
 Something a plot can show. Rust: `trait PlotItem`.

 Rust's default trait methods that only read the base (`name`, `highlight`, `highlighted`, `allow_hover`, `id`)
 and `color` are methods on the interface type (`item.name()` etc.). The per-type `color` is the interface method
 `item_color` and `base` / `base_mut` are one `base()`: items have builder methods `color(..)`, `name(..)`,
 `highlight(..)`, `allow_hover(..)` and `id(..)` that C3 would not allow next to dynamic methods of the same name.
 Types without a default implementation in C3 (`find_closest`, `on_hover`) forward to `default_find_closest` /
 `default_on_hover`.
*>
interface PlotItem
{
	<* Add the shapes that draw the item. Rust: `PlotItem::shapes`. *>
	fn void shapes(Ui* ui, PlotTransform* transform, List{Shape}* shapes);
	<* Generate points of function-based items for the visible x range. Rust: `PlotItem::initialize`. *>
	fn void initialize(double x_min, double x_max);
	<* The item's color (TRANSPARENT: none / pick automatically). Rust: `PlotItem::color` (renamed: clashes with the builders). *>
	fn Color32 item_color();
	<* The item's geometry. Rust: `PlotItem::geometry`. *>
	fn PlotGeometry geometry();
	<* The item's data bounds. Rust: `PlotItem::bounds`. *>
	fn PlotBounds bounds();
	<* The shared base data. Rust: `PlotItem::base` and `base_mut`. *>
	fn PlotItemBase* base();
	<* Find the closest element in the item to `point`. Rust: `PlotItem::find_closest`. *>
	fn ClosestElem? find_closest(Pos2 point, PlotTransform* transform);
	<* Handle hover events: paint the highlight and rulers of `elem`. Rust: `PlotItem::on_hover`. *>
	fn void on_hover(Response* plot_area_response, ClosestElem elem, List{Shape}* shapes, List{Cursor}* cursors,
	                 PlotConfig* plot, LabelFormatter* label_formatter);
}

<* The item's name. Rust: `PlotItem::name`. *>
fn String PlotItem.name(self) => self.base().name;
<* The item's color. Rust: `PlotItem::color`. *>
fn Color32 PlotItem.color(self) => self.item_color();
<* Highlight the item. Rust: `PlotItem::highlight`. *>
fn void PlotItem.highlight(self) => self.base().highlight = true;
<* Is the item highlighted? Rust: `PlotItem::highlighted`. *>
fn bool PlotItem.highlighted(self) => self.base().highlight;
<* Can the user hover the item? Rust: `PlotItem::allow_hover`. *>
fn bool PlotItem.allow_hover(self) => self.base().allow_hover;
<* The item's id; it only identifies the item within its plot. Rust: `PlotItem::id`. *>
fn ItemId PlotItem.id(self) => self.base().id;

<*
 `find_closest` for items with point geometry: the nearest point. Rust's default `PlotItem::find_closest`.
 @return? NO_ELEMENT
*>
fn ClosestElem? default_find_closest(PlotItem item, Pos2 point, PlotTransform* transform)
{
	PlotGeometry g = item.geometry();
	if (g.kind != POINTS) return NO_ELEMENT~;
	return closest_point(g.points, point, transform);
}

<*
 The point nearest to `point`.
 @return? NO_ELEMENT
*>
fn ClosestElem? closest_point(PlotPoint[] points, Pos2 point, PlotTransform* transform) @private
{
	if (points.len == 0) return NO_ELEMENT~;
	ClosestElem best = { 0, float::inf };
	foreach (i, v : points)
	{
		float d = (point - transform.position_from_point(v)).length_sq();
		if (d < best.dist_sq) best = { i, d };
	}
	return best;
}

<* `on_hover` for items with point geometry: a dot, rulers and the label. Rust's default `PlotItem::on_hover`. *>
fn void default_on_hover(PlotItem item, Response* plot_area_response, ClosestElem elem, List{Shape}* shapes,
                         List{Cursor}* cursors, PlotConfig* plot, LabelFormatter* label_formatter)
{
	PlotGeometry g = item.geometry();
	if (g.kind != POINTS || elem.index >= g.points.len) return;
	PlotPoint value = g.points[elem.index];
	Pos2 pointer = plot.transform.position_from_point(value);
	shapes.push(shape::circle_filled(pointer, 3.0f, rulers_color(plot.ui)));
	rulers_and_tooltip_at_value(plot_area_response, value, item.name(), true, elem.index, plot, cursors, label_formatter);
}

<*
 Draw a cross of horizontal and vertical rulers at `value` (if enabled) and, with a label formatter, a tooltip
 describing the coordinate. `value` is used for the text displaying the X/Y coordinates.
 Rust: `rulers_and_tooltip_at_value`.
*>
fn void rulers_and_tooltip_at_value(Response* plot_area_response, PlotPoint value, String name, bool near_point,
                                    sz index, PlotConfig* plot, List{Cursor}* cursors, LabelFormatter* label_formatter) @private
{
	if (plot.show_crosshair)
	{
		if (plot.show_x) cursors.push({ .kind = VERTICAL, .x = value.x });
		if (plot.show_y) cursors.push({ .kind = HORIZONTAL, .y = value.y });
	}
	if (!label_formatter || !label_formatter.func) return;
	HoverPosition pos = near_point ? (HoverPosition){ NEAR_DATA_POINT, name, value, index } : (HoverPosition){ .kind = ELSEWHERE, .position = value };
	String? text = label_formatter.func(&pos, label_formatter.user);
	if (catch text) return;
	// We show the tooltip as soon as we're hovering the plot area:
	Context* ctx = plot_area_response.ctx;
	float tooltip_width = ctx.style.spacing.tooltip_width;
	Tooltip tooltip = tooltip::always_open(ctx, plot_area_response.layer_id, plot_area_response.id, popup_anchor::pointer());
	tooltip.popup = tooltip.popup.width(tooltip_width);
	(void)tooltip.gap(12.0f).show(fn (Ui* ui, void* t) {
		ui.set_max_width(ui.ctx.style.spacing.tooltip_width);
		ui.label(*(String*)t);
	}, &text);
}

// ---------------------------------------------------------------------------
// RectElement (rect_elem.rs)

<*
 Rectangular value-like elements such as bars and boxes. Rust: `RectElement` (crate-private trait). Methods whose
 Rust names clash with fields or builders are prefixed `elem_`.
*>
interface RectElement
{
	<* Rust: `RectElement::name`. *>
	fn String elem_name();
	<* Rust: `RectElement::bounds_min`. *>
	fn PlotPoint bounds_min();
	<* Rust: `RectElement::bounds_max`. *>
	fn PlotPoint bounds_max();
	<*
	 At which values (output; usually Y) there is a ruler (usually horizontal), allocated with `allocator`.
	 Rust: `RectElement::values_with_ruler`.
	*>
	fn PlotPoint[] values_with_ruler(Allocator allocator = tmem);
	<* The diagram's orientation (vertical/horizontal). Rust: `RectElement::orientation`. *>
	fn Orientation elem_orientation();
	<* Right top of the rectangle (position of the text). Rust: `RectElement::corner_value`. *>
	fn PlotPoint corner_value();
	<* Debug formatting for the hovered-over value, if none is specified by the user; in `tmem`. Rust: `RectElement::default_values_format`. *>
	fn String default_values_format(PlotTransform* transform);
}

<* Bounds of the element. Rust: `RectElement::bounds`. *>
fn PlotBounds RectElement.elem_bounds(self)
{
	PlotBounds b = NOTHING;
	b.extend_with(self.bounds_min());
	b.extend_with(self.bounds_max());
	return b;
}
<* At which argument (input; usually X) there is a ruler (usually vertical): one at the center. Rust: `RectElement::arguments_with_ruler`. *>
fn PlotPoint RectElement.argument_with_ruler(self) => self.elem_bounds().center();

<* (argument, value) as a point, taking the orientation into account. Rust: `RectElement::point_at`. *>
fn PlotPoint point_at(Orientation orientation, double argument, double value) @private
	=> orientation == HORIZONTAL ? (PlotPoint){ value, argument } : (PlotPoint){ argument, value };

<* Rulers and the value text of a hovered bar or box. Rust: `add_rulers_and_text`. *>
fn void add_rulers_and_text(RectElement elem, PlotConfig* plot, String text, bool has_text, List{Shape}* shapes,
                            List{Cursor}* cursors) @private
{
	Orientation orientation = elem.elem_orientation();
	bool show_argument = (plot.show_x && orientation == VERTICAL) || (plot.show_y && orientation == HORIZONTAL);
	bool show_values = (plot.show_y && orientation == VERTICAL) || (plot.show_x && orientation == HORIZONTAL);
	if (show_argument)
	{
		PlotPoint pos = elem.argument_with_ruler();
		cursors.push(orientation == HORIZONTAL ? (Cursor){ .kind = HORIZONTAL, .y = pos.y } : (Cursor){ .kind = VERTICAL, .x = pos.x });
	}
	if (show_values)
	{
		foreach (pos : elem.values_with_ruler())
		{
			cursors.push(orientation == HORIZONTAL ? (Cursor){ .kind = VERTICAL, .x = pos.x } : (Cursor){ .kind = HORIZONTAL, .y = pos.y });
		}
	}
	if (!has_text)
	{
		text = elem.elem_name();
		if (show_values) text = string::tformat("%s\n%s", text, elem.default_values_format(plot.transform));
	}
	Ui* ui = plot.ui;
	FontId font_id = ui.style.text_style_font(BODY);
	Color32 color = ui.style.visuals.text_color();
	Galley* g = ui.painter.layout_no_wrap(text, font_id, color);
	Pos2 anchor = plot.transform.position_from_point(elem.corner_value()) + (Vec2){ 3.0f, -2.0f };
	Rect r = emath::LEFT_BOTTOM.anchor_size(anchor, g.size());
	shapes.push(shape::galley(r.min - g.rect.min, g, color));
}

<* Copy `item` into the frame allocator. *>
macro frame_copy(Context* ctx, item) @private
{
	var copy = alloc::new(ctx.frame_allocator(), $Typeof(item));
	*copy = item;
	return copy;
}

<* Constructors of `PlotItemBase` (Rust: `PlotItemBase::...`). *>
module egui_plot::plot_item_base;
import egui_plot;

<* A base named `name`, with an id derived from the name. Rust: `PlotItemBase::new`. *>
fn PlotItemBase new(String name) => { name, item_id::new(name), false, true };
