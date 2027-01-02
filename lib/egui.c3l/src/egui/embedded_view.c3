<*
 Embedded views: UI handled and rendered by the OS and not egui. For example web views, videos, etc.
 (egui/src/embedded_view.rs).

 Embedded views can either be shown above or below the egui surface. Below usually works better since shadows,
 backdrops and rounded corners on top of the embedded view can be displayed correctly.

 egui also reports where it paints over a view (`EmbeddedViewOutput.egui_paint_areas`) and where it takes the
 pointer input from the view (`EmbeddedViewOutput.egui_input_areas`). With these, the integration keeps egui's
 tooltips and popups over a view visible and interactive.
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::math @norecurse;

<* Whether the `EmbeddedView` will be shown above or below the egui surface. Rust: `egui::EmbeddedViewPlacement`. *>
enum EmbeddedViewPlacement : char
{
	BELOW, // under egui's surface, showing through where egui clears the surface to transparent (the default)
	ABOVE, // over egui's surface: the view has to mask out what egui paints over it
}

<*
 A widget that reserves a rect of the UI for an embedded view, which the platform draws, such as a web view.
 Rust: `egui::EmbeddedView`.

 At the end of the pass, egui reports where the view goes in `PlatformOutput.embedded_views`. A view that is not
 on screen is missing from that list, and the integration should hide it.

 Added with `Ui.add`, the widget allocates its rect and its `Response` senses clicks and drags.
 `show_in` instead puts the view in a rect that is already allocated.
*>
struct EmbeddedView (Widget)
{
	Id id; // identifies the view in `EmbeddedViewOutput.id`
	bool has_size; // is `size_` set
	Vec2 size_; // the size `Ui.add` allocates (default: all available space)
	EmbeddedViewPlacement side; // below or above egui's surface
	bool has_clear; // is `clear_` set
	bool clear_; // clear the visible rect to transparent (default: when below)
}

<* Sets the size of the rect that `Ui.add` allocates for the view. Rust: `EmbeddedView::size`. *>
fn EmbeddedView EmbeddedView.size(self, Vec2 size) { self.has_size = true; self.size_ = size; return self; }
<* Places the view below or above egui's surface. Rust: `EmbeddedView::placement`. *>
fn EmbeddedView EmbeddedView.placement(self, EmbeddedViewPlacement side) { self.side = side; return self; }
<* Places the view above egui's surface. Rust: `EmbeddedView::above`. *>
fn EmbeddedView EmbeddedView.above(self) => self.placement(ABOVE);
<* Places the view below egui's surface (the default). Rust: `EmbeddedView::below`. *>
fn EmbeddedView EmbeddedView.below(self) => self.placement(BELOW);
<*
 Whether egui clears the visible part of the view's rect to transparent with `Shape` CLEAR.
 Default: true below egui's surface, false above it. Rust: `EmbeddedView::clear`.
*>
fn EmbeddedView EmbeddedView.clear(self, bool clear) { self.has_clear = true; self.clear_ = clear; return self; }

<*
 Shows the view in `rect` of `ui`, a rect that is already allocated. Allocates no space and senses no input.
 Rust: `EmbeddedView::show_in`.
*>
fn void EmbeddedView.show_in(self, Ui* ui, Rect rect)
{
	if (!ui.is_rect_visible(rect)) return;
	bool clear = self.has_clear ? self.clear_ : self.side == BELOW;
	// The painter's clip rect limits the clear to the visible part of `rect`.
	if (clear) ui.painter.add(shape::clear(rect));
	EmbeddedViewShown shown = {
		.id = self.id,
		.side = self.side,
		.layer = ui.layer_id(),
		.rect = rect,
		.visible = rect.intersect(ui.clip_rect()),
	};
	ui.ctx.pass_state_.embedded_views.push(shown);
}

<* Allocate the rect, sense clicks and drags, and show the view. Rust: `impl Widget for EmbeddedView`. *>
fn Response EmbeddedView.ui(&self, Ui* ui) @dynamic
{
	Rect rect = ui.allocate_space(self.has_size ? self.size_ : ui.available_size());
	Response response = ui.interact(rect, self.id, sense::click_and_drag());
	self.show_in(ui, rect);
	return response;
}

<*
 Where an `EmbeddedView` goes this pass, as reported in `PlatformOutput.embedded_views`. All rects are in ui points,
 in viewport coordinates (transformed layers included). The slices are frame allocated. Rust: `egui::EmbeddedViewOutput`.
*>
struct EmbeddedViewOutput
{
	Id id; // the id passed to `embedded_view::new`
	EmbeddedViewPlacement side; // below or above egui's surface
	usz z_index; // how the views stack among each other (higher is in front); compare only views of the same side
	Rect rect; // the full rect, including any part that is clipped out
	Rect visible; // the part of `rect` inside the clip rect of the view's Ui, rounded to physical pixels
	Rect[] egui_paint_areas; // the parts of `visible` that egui paints over (other layers in front only)
	Rect[] egui_input_areas; // the parts of `visible` where egui takes the pointer input (other layers in front only)
}

<* The parts of `visible` where the view gets the pointer input. Rust: `EmbeddedViewOutput::view_input_areas`. *>
fn Rect[] EmbeddedViewOutput.view_input_areas(&self, Allocator allocator = tmem)
	=> self.visible.subtract(allocator, self.egui_input_areas);

<* The parts of `visible` where the view shows (its mask when above). Rust: `EmbeddedViewOutput::view_paint_areas`. *>
fn Rect[] EmbeddedViewOutput.view_paint_areas(&self, Allocator allocator = tmem)
	=> self.visible.subtract(allocator, self.egui_paint_areas);

<*
 The parts of `visible` that egui neither paints over nor takes the pointer input from.
 Rust: `EmbeddedViewOutput::view_input_and_paint_areas`.
*>
fn Rect[] EmbeddedViewOutput.view_input_and_paint_areas(&self, Allocator allocator = tmem)
{
	Rect[] egui_areas = alloc::new_array(tmem, Rect, self.egui_paint_areas.len + self.egui_input_areas.len);
	egui_areas[:self.egui_paint_areas.len] = self.egui_paint_areas[..];
	egui_areas[self.egui_paint_areas.len..] = self.egui_input_areas[..];
	return self.visible.subtract(allocator, egui_areas);
}

<* An `EmbeddedView` that is on screen this pass (crate-private in Rust: `EmbeddedViewShown`). *>
struct EmbeddedViewShown
{
	Id id;
	EmbeddedViewPlacement side;
	LayerId layer;
	Rect rect; // in the coordinates of `layer`, like `visible`
	Rect visible; // the part of `rect` inside the clip rect of the view's Ui
}

<* `rect` of `layer` in viewport coordinates. *>
fn Rect embedded_view_to_global(Memory* memory, LayerId layer, Rect rect) @private
{
	if (try t = memory.to_global.get(layer)) return t * rect;
	return rect;
}

fn bool layer_list_contains(LayerId[] list, LayerId layer) @private
{
	foreach (l : list) if (l.eq(layer)) return true;
	return false;
}

<*
 Computes the output of the views on screen this pass (allocated with `allocator`). Call it after the areas'
 end of pass, and before the layer transforms are applied to the graphics. Rust: `embedded_view::outputs`.
*>
fn EmbeddedViewOutput[] embedded_view_outputs(Allocator allocator, EmbeddedViewShown[] shown, Memory* memory,
	WidgetRects* widgets, GraphicLayers* graphics, float pixels_per_point) @private
{
	if (shown.len == 0) return {};
	// The areas in paint order: by `Order`, then by their z-order.
	List{LayerId} order_list;
	order_list.init(tmem);
	foreach (Order o : Order::values)
	{
		foreach (l : memory.areas.order) if (l.order == o) order_list.push(l);
	}
	LayerId[] order = order_list.array_view();

	// The layers that aren't areas, such as the one of a drag-and-drop preview. egui paints them after the
	// areas of the same `Order`.
	List{LayerId} others_list;
	others_list.init(tmem);
	foreach (Order o : Order::values)
	{
		foreach (l : graphics.painted_layer_ids(tmem))
		{
			if (l.order == o && !layer_list_contains(order, l) && !layer_list_contains(others_list.array_view(), l)) others_list.push(l);
		}
		foreach (l : widgets.layer_ids(tmem))
		{
			if (l.order == o && !layer_list_contains(order, l) && !layer_list_contains(others_list.array_view(), l)) others_list.push(l);
		}
	}
	LayerId[] other_layers = others_list.array_view();

	EmbeddedViewOutput[] outputs = alloc::new_array(allocator, EmbeddedViewOutput, shown.len);
	foreach (i, &view : shown)
	{
		Rect rect = embedded_view_to_global(memory, view.layer, view.rect);
		Rect visible = embedded_view_to_global(memory, view.layer, view.visible).round_to_pixels(pixels_per_point);

		bool in_order = false;
		usz z_index = 0;
		for (usz k = order.len; k > 0; k--)
		{
			if (order[k - 1].eq(view.layer))
			{
				in_order = true;
				z_index = k;
				break;
			}
		}
		if (!in_order)
		{
			// A view in a layer that isn't an area is in front of the areas of its `Order`.
			for (usz k = order.len; k > 0; k--)
			{
				if (order[k - 1].order.ordinal <= view.layer.order.ordinal)
				{
					z_index = k;
					break;
				}
			}
		}
		LayerId[] areas_above = order[z_index..];
		List{LayerId} others_above;
		others_above.init(tmem);
		foreach (l : other_layers)
		{
			if (l.eq(view.layer)) continue;
			if (view.layer.order.ordinal < l.order.ordinal || (view.layer.order == l.order && in_order)) others_above.push(l);
		}

		List{Rect} paint_areas;
		paint_areas.init(allocator);
		foreach (l : areas_above)
		{
			if (!memory.areas.is_visible(l)) continue;
			Rect? area_rect = memory.area_rect(l.id);
			if (catch area_rect) continue;
			Rect r = embedded_view_to_global(memory, l, area_rect).intersect(visible);
			if (r.is_positive()) paint_areas.push(r);
		}
		foreach (l : others_above)
		{
			PaintList*? list = graphics.get(l);
			if (catch list) continue;
			bool has_bounds = false;
			Rect bounds;
			foreach (&shape : list.all_entries())
			{
				Rect b = shape.shape.visual_bounding_rect().intersect(shape.clip_rect);
				if (!b.is_positive()) continue;
				bounds = has_bounds ? bounds | b : b;
				has_bounds = true;
			}
			if (!has_bounds) continue;
			Rect r = embedded_view_to_global(memory, l, bounds).intersect(visible);
			if (r.is_positive()) paint_areas.push(r);
		}

		List{Rect} input_areas;
		input_areas.init(tmem);
		foreach (l : areas_above) collect_input_areas(&input_areas, memory, widgets, l, visible);
		foreach (l : others_above) collect_input_areas(&input_areas, memory, widgets, l, visible);

		outputs[i] = {
			.id = view.id,
			.side = view.side,
			.z_index = z_index,
			.rect = rect,
			.visible = visible,
			.egui_paint_areas = paint_areas.array_view(),
			.egui_input_areas = without_contained(allocator, input_areas.array_view()),
		};
	}
	return outputs;
}

<* Add the interact rects of the interactive widgets of `layer`, within `visible`. *>
fn void collect_input_areas(List{Rect}* out, Memory* memory, WidgetRects* widgets, LayerId layer, Rect visible) @private
{
	foreach (&w : widgets.list)
	{
		if (!w.layer_id.eq(layer) || !w.sense.interactive()) continue;
		Rect r = embedded_view_to_global(memory, w.layer_id, w.interact_rect).intersect(visible);
		if (r.is_positive()) out.push(r);
	}
}

<*
 The rects of `rects` that don't lie inside another one, largest first (allocated with `allocator`).
 Rust: `embedded_view::without_contained`.
*>
fn Rect[] without_contained(Allocator allocator, Rect[] rects) @private
{
	// Sorting by area, largest first, means a rect can only lie inside one that was kept before it.
	Rect[] sorted = alloc::new_array(tmem, Rect, rects.len);
	sorted[..] = rects[..];
	for (usz i = 1; i < sorted.len; i++)
	{
		Rect r = sorted[i];
		usz j = i;
		while (j > 0 && sorted[j - 1].area() < r.area())
		{
			sorted[j] = sorted[j - 1];
			j--;
		}
		sorted[j] = r;
	}
	List{Rect} kept;
	kept.init(allocator);
	foreach (r : sorted)
	{
		bool inside = false;
		foreach (outer : kept) if (outer.contains_rect(r)) inside = true;
		if (!inside) kept.push(r);
	}
	return kept.array_view();
}

<* Constructors of `EmbeddedView`. *>
module egui::embedded_view;
import egui;

<*
 Creates the embedded view `id`, below egui's surface. `id` must be unique among the embedded views.
 Rust: `EmbeddedView::new`.
*>
fn EmbeddedView new(Id id) => { .id = id, .side = BELOW };
