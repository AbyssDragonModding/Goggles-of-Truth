<*
 Hit testing: which widgets are under (or close to) the pointer, and which of them gets a click or a drag
 (egui/src/hit_test.rs). `Context.compute_hits` runs `hit_test::hit_test` at the start of each pass.
*>
module egui;
import emath, std::collections::list, std::collections::map;

<*
 Result of a hit-test against `WidgetRects`: what is under the mouse pointer. This doesn't care if the mouse button
 is pressed or not, or if we're currently already dragging something. Rust: `egui::hit_test::WidgetHits`.
*>
struct WidgetHits
{
	<* All widgets close to the pointer, back-to-front (a superset of the others). Allocated by `hit_test`. *>
	WidgetRect[] close;
	<*
	 All widgets that contain the pointer, back-to-front: both a Window and the Button in it can contain the
	 pointer. Some of these may be widgets in a layer below the top-most layer. Used for hovering.
	*>
	WidgetRect[] contains_pointer;
	bool has_click; // is `click` set
	<* The widget that would be clicked. *>
	WidgetRect click;
	bool has_drag; // is `drag` set
	<* The widget that would be dragged. *>
	WidgetRect drag;
}

<* The widget that would be clicked, if any. *>
fn WidgetRect? WidgetHits.click_widget(&self) => self.has_click ? self.click : NOT_FOUND~;
<* The widget that would be dragged, if any. *>
fn WidgetRect? WidgetHits.drag_widget(&self) => self.has_drag ? self.drag : NOT_FOUND~;

module egui::hit_test;
import egui, emath, std::collections::list, std::collections::map;

<*
 Find the top or closest widgets to the given position, none which is further away than `search_radius`.
 `layer_order` is the paint order of the layers to test (back-to-front), `layer_to_global` the layer transforms
 (`Memory.to_global`). The lists of the result are allocated with `allocator`; the returned widget rects are in
 their layer's coordinates. Rust: `egui::hit_test::hit_test`.
*>
fn WidgetHits hit_test(WidgetRects* widgets, LayerId[] layer_order, HashMap{LayerId, TSTransform}* layer_to_global, Pos2 pos,
	float search_radius, Allocator allocator = tmem)
{
	float search_radius_sq = search_radius * search_radius;

	// First pass: find the few widgets close to the given position, sorted back-to-front.
	List{WidgetRect} close;
	close.init(allocator);
	foreach (layer : layer_order)
	{
		if (!layer.order.allow_interaction()) continue;
		// Transform the position into the local coordinate space of the layer:
		Pos2 pos_in_layer = pos;
		if (layer_to_global && layer_to_global.is_initialized())
		{
			if (try to_global = layer_to_global.get(layer)) pos_in_layer = to_global.inverse() * pos;
		}
		foreach (&w : widgets.list)
		{
			if (!w.layer_id.eq(layer)) continue;
			if (w.interact_rect.is_negative() || w.rect.any_nan() || w.interact_rect.any_nan()) continue;
			if (w.interact_rect.distance_sq_to_pos(pos_in_layer) <= search_radius_sq) close.push(*w);
		}
	}

	// Transform to global coordinates:
	if (layer_to_global && layer_to_global.is_initialized())
	{
		foreach (&hit : close)
		{
			if (try to_global = layer_to_global.get(hit.layer_id)) *hit = hit.transform(to_global);
		}
	}

	// Protect against bad input and transforms.
	for (sz i = close.len(); i > 0; i--)
	{
		WidgetRect* w = &close[i - 1];
		if (w.rect.any_nan() || w.interact_rect.any_nan()) close.remove_at(i - 1);
	}

	// When using layer transforms it is common to stack layers close to each other (e.g. a resize separator on a
	// panel, with transform layers on either side). Iterate over the hits top-to-bottom, collecting their layers,
	// and stop at the first hit that covers the whole search area: nothing behind its layer can be interacted with.
	List{LayerId} included_layers;
	included_layers.init(tmem);
	for (sz i = close.len(); i > 0; i--)
	{
		WidgetRect* hit = &close[i - 1];
		bool known = false;
		foreach (l : included_layers) if (l.eq(hit.layer_id)) known = true;
		if (!known) included_layers.push(hit.layer_id);
		if (contains_circle(hit.interact_rect, pos, search_radius)) break;
	}
	for (sz i = close.len(); i > 0; i--)
	{
		bool included = false;
		foreach (l : included_layers) if (l.eq(close[i - 1].layer_id)) included = true;
		if (!included) close.remove_at(i - 1);
	}

	// A disabled widget is treated as if it isn't sensing anything.
	foreach (&w : close)
	{
		if (!w.enabled)
		{
			w.sense.click = false;
			w.sense.drag = false;
		}
	}

	// Widgets hidden behind another widget (fully contained by a widget on a different layer on top of it) are
	// discarded: it prevents "hovering through" widgets when there is a clickable widget behind.
	List{Id} hidden;
	hidden.init(tmem);
	foreach (i, &current : close)
	{
		for (sz j = i + 1; j < close.len(); j++)
		{
			WidgetRect* next = &close[j];
			if (next.interact_rect.contains_rect(current.interact_rect) && !current.layer_id.eq(next.layer_id))
			{
				hidden.push(current.id);
				break;
			}
		}
	}
	for (sz i = close.len(); i > 0; i--)
	{
		foreach (id : hidden)
		{
			if (close[i - 1].id == id)
			{
				close.remove_at(i - 1);
				break;
			}
		}
	}

	WidgetHits hits = hit_test_on_close(close.array_view(), pos);

	List{WidgetRect} contains_pointer;
	contains_pointer.init(allocator);
	foreach (&w : close) if (w.interact_rect.contains(pos)) contains_pointer.push(*w);

	// Undo the to-global transform: go back to local layer coordinates.
	foreach (&w : close) restore_widget_rect(widgets, w);
	foreach (&w : contains_pointer) restore_widget_rect(widgets, w);
	if (hits.has_click) restore_widget_rect(widgets, &hits.click);
	if (hits.has_drag) restore_widget_rect(widgets, &hits.drag);
	hits.close = close.array_view();
	hits.contains_pointer = contains_pointer.array_view();
	return hits;
}

<* The widget rect as registered (in its layer's coordinates). *>
fn void restore_widget_rect(WidgetRects* widgets, WidgetRect* w) @private
{
	if (try original = widgets.get(w.id)) *w = *original;
}

<* Does the rectangle contain the whole circle? Rust: `contains_circle`. *>
fn bool contains_circle(Rect interact_rect, Pos2 pos, float radius) @private => interact_rect.shrink(radius).contains(pos);

<* Which widgets to consider. *>
alias WidgetFilter @private = fn bool(WidgetRect* w, Id exclude);

fn bool senses_click(WidgetRect* w, Id exclude) @private => w.sense.senses_click();
fn bool senses_drag(WidgetRect* w, Id exclude) @private => w.sense.senses_drag();
fn bool senses_any(WidgetRect* w, Id exclude) @private => w.sense.senses_click() || w.sense.senses_drag();
fn bool senses_drag_other(WidgetRect* w, Id exclude) @private => w.sense.senses_drag() && w.id != exclude;

<* The last widget (the top-most one) of the closest ones within `max_dist` of `pos`. Rust: `find_closest_within`. *>
fn WidgetRect? find_closest_within(WidgetRect[] widgets, WidgetFilter filter, Pos2 pos, float max_dist, Id exclude = egui::ID_NULL) @private
{
	WidgetRect* closest = null;
	float closest_dist_sq = max_dist * max_dist;
	foreach (&widget : widgets)
	{
		if (!filter(widget, exclude) || widget.interact_rect.is_negative()) continue;
		float dist_sq = widget.interact_rect.distance_sq_to_pos(pos);
		if (dist_sq <= closest_dist_sq)
		{
			closest_dist_sq = dist_sq;
			closest = widget;
		}
	}
	if (!closest) return NOT_FOUND~;
	return *closest;
}

<* Rust: `find_closest`. *>
fn WidgetRect? find_closest(WidgetRect[] widgets, WidgetFilter filter, Pos2 pos, Id exclude = egui::ID_NULL) @private
	=> find_closest_within(widgets, filter, pos, float::inf, exclude);

fn WidgetHits hits(WidgetRect* click, WidgetRect* drag) @private
{
	WidgetHits h;
	if (click) { h.has_click = true; h.click = *click; }
	if (drag) { h.has_drag = true; h.drag = *drag; }
	return h;
}

<*
 Decide which of the `close` widgets (in paint order, all close to `pos`) gets the click and the drag.
 Rust: `hit_test::hit_test_on_close`.
*>
fn WidgetHits hit_test_on_close(WidgetRect[] close, Pos2 pos)
{
	WidgetRect? hit_click = find_closest_within(close, &senses_click, pos, 0.0f);
	WidgetRect? hit_drag = find_closest_within(close, &senses_drag, pos, 0.0f);

	if (catch hit_click)
	{
		if (catch hit_drag)
		{
			// No direct hit on anything. Find the closest interactive widget.
			WidgetRect? closest = find_closest(close, &senses_any, pos);
			if (catch closest) return {};
			return hits(closest.sense.senses_click() ? &closest : null, closest.sense.senses_drag() ? &closest : null);
		}
		// We have a perfect hit on a drag, but not on a click.
		// We have a direct hit on something that implements drag. This could be a big background thing, like a
		// window, or a thin resize handle. Is there something close that senses clicks?
		WidgetRect? closest_click = find_closest(close, &senses_click, pos);
		if (try closest_click)
		{
			if (closest_click.sense.senses_drag())
			{
				// The close widget also senses drag: it gets both, if it is in the drag widget.
				if (hit_drag.interact_rect.contains_rect(closest_click.interact_rect)) return hits(&closest_click, &closest_click);
				return hits(null, &hit_drag);
			}
			// The close widget only senses clicks: it gets the click and the drag widget the drag.
			if (hit_drag.interact_rect.contains_rect(closest_click.interact_rect)) return hits(&closest_click, &hit_drag);
			return hits(null, &hit_drag);
		}
		// No close clicks. Is there a close drag inside the drag widget (e.g. a resize handle in a window)?
		WidgetRect? closest_drag = find_closest(close, &senses_drag_other, pos, hit_drag.id);
		if (try closest_drag)
		{
			if (hit_drag.interact_rect.contains_rect(closest_drag.interact_rect)) return hits(null, &closest_drag);
		}
		return hits(null, &hit_drag);
	}

	if (catch hit_drag) return hits(&hit_click, null); // only a perfect click hit

	// We have a perfect hit on both click and drag. Which is the topmost?
	sz click_idx = sz::max;
	sz drag_idx = sz::max;
	foreach (i, &w : close)
	{
		if (click_idx == sz::max && w.id == hit_click.id) click_idx = i;
		if (drag_idx == sz::max && w.id == hit_drag.id) drag_idx = i;
	}
	if (drag_idx < click_idx)
	{
		// The click is on top of the drag.
		if (hit_click.sense.senses_drag()) return hits(&hit_click, &hit_click);
		return hits(&hit_click, &hit_drag);
	}
	// The drag is on top of the click.
	if (hit_drag.sense.senses_click()) return hits(&hit_drag, &hit_drag);
	return hits(null, &hit_drag);
}
