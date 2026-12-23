<*
 The widgets registered during a pass, used for hit testing and focus (egui/src/widget_rect.rs), and the Context
 methods that read them. `WidgetRect` is in context.c3.
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<* How to handle multiple calls to `Response.interact` and `Ui.interact_opt`; options for `Context.interact` (Rust: `egui::InteractOptions`). *>
struct InteractOptions
{
	<* If we call interact on the same widget multiple times, should we move it to the top on subsequent calls? *>
	bool move_to_top; // move an already registered widget to the top of its layer (e.g. a dragged item)
}

<*
 Stores the `WidgetRect`s of all widgets generated during a single egui update/frame, in the order they were
 registered. Rust: `egui::WidgetRects`.

 All `Ui`s have a `WidgetRect`. It is created when the `Ui` is made, with `rect::NOTHING`, and updated with the
 correct `Rect` when the `Ui` is closed.
*>
struct WidgetRects
{
	List{WidgetRect} list; // all widgets, in registration order
	<* Info about some widgets. Only filled in if the widget is interacted with, or if this is a debug build. *>
	HashMap{Id, WidgetInfo} infos; // see `set_info`
}

<* Allocate (with `allocator`, which lives as long as this). *>
fn void WidgetRects.init(&self, Allocator allocator)
{
	self.list.init(allocator);
	self.infos.init(allocator);
}

<* Free the storage. *>
fn void WidgetRects.free(&self)
{
	self.list.free();
	self.infos.free();
}

<* Clear the contents (remove all widgets) while retaining allocated memory. Rust: `WidgetRects::clear`. *>
fn void WidgetRects.clear(&self)
{
	self.list.clear();
	self.infos.clear();
}

<* Number of widgets. *>
fn usz WidgetRects.len(&self) => (usz)self.list.len();

<* All known layers with widgets, in first-use order. Rust: `WidgetRects::layer_ids`. *>
fn LayerId[] WidgetRects.layer_ids(&self, Allocator allocator = tmem)
{
	List{LayerId} ids;
	ids.init(allocator);
	foreach (&w : self.list)
	{
		bool known = false;
		foreach (l : ids) if (l.eq(w.layer_id)) known = true;
		if (!known) ids.push(w.layer_id);
	}
	return ids.array_view();
}

<* The widgets of each layer (pairs of layer and widgets). Rust: `WidgetRects::layers`. *>
struct WidgetRectsLayer
{
	LayerId layer_id;
	WidgetRect[] widgets;
}

<* The widgets of each layer, in layer first-use order. Rust: `WidgetRects::layers`. *>
fn WidgetRectsLayer[] WidgetRects.layers(&self, Allocator allocator = tmem)
{
	LayerId[] ids = self.layer_ids(allocator);
	List{WidgetRectsLayer} out;
	out.init(allocator);
	foreach (l : ids) out.push({ l, self.get_layer(l, allocator) });
	return out.array_view();
}

<* The widget with this id. Rust: `WidgetRects::get`. *>
fn WidgetRect*? WidgetRects.get(&self, Id id)
{
	foreach (&w : self.list) if (w.id == id) return w;
	return NOT_FOUND~;
}

<* In which layer, and in which order in that layer? The layer of a widget and its index among that layer's widgets (paint order). Rust: `WidgetRects::order`. *>
fn LayerId? WidgetRects.order(&self, Id id, usz* idx_in_layer = null)
{
	WidgetRect* w = self.get(id)!;
	usz n = 0;
	foreach (&o : self.list)
	{
		if (o.id == id) break;
		if (o.layer_id.eq(w.layer_id)) n++;
	}
	if (idx_in_layer) *idx_in_layer = n;
	return w.layer_id;
}

<* Is the widget registered? Rust: `WidgetRects::contains`. *>
fn bool WidgetRects.contains(&self, Id id) => @ok(self.get(id));

<* All widgets in this layer, sorted back-to-front (paint order). Rust: `WidgetRects::get_layer`. *>
fn WidgetRect[] WidgetRects.get_layer(&self, LayerId layer_id, Allocator allocator = tmem)
{
	List{WidgetRect} out;
	out.init(allocator);
	foreach (&w : self.list) if (w.layer_id.eq(layer_id)) out.push(*w);
	return out.array_view();
}

<*
 Insert the given widget rect in the given layer (register a widget). A widget registered twice in a pass is merged: the last rects win, senses and `enabled` are
 combined, and `options.move_to_top` moves it to the top of its layer. Rust: `WidgetRects::insert`.
*>
fn WidgetRect* WidgetRects.insert(&self, LayerId layer_id, WidgetRect widget_rect, InteractOptions options = {})
{
	foreach (i, &existing : self.list)
	{
		if (existing.id != widget_rect.id) continue;
		existing.rect = widget_rect.rect;
		existing.interact_rect = widget_rect.interact_rect;
		existing.sense = existing.sense.union_(widget_rect.sense);
		existing.enabled |= widget_rect.enabled;
		existing.invisible &= widget_rect.invisible; // Rust: `existing.visible |= widget_rect.visible`
		if (!options.move_to_top || i + 1 == self.list.len()) return existing;
		WidgetRect w = *existing;
		self.list.remove_at(i);
		self.list.push(w);
		return &self.list[self.list.len() - 1];
	}
	widget_rect.layer_id = layer_id;
	self.list.push(widget_rect);
	return &self.list[self.list.len() - 1];
}

<* Store the accessibility/debug info of a widget. Rust: `WidgetRects::set_info`. *>
fn void WidgetRects.set_info(&self, Id id, WidgetInfo info)
{
	self.infos.set(id, info);
}

<* The info stored with `set_info`. Rust: `WidgetRects::info`. *>
fn WidgetInfo*? WidgetRects.info(&self, Id id) => self.infos.get_ref(id);

// ---------------------------------------------------------------------------
// Context

<*
 The response of a widget as of the previous pass, before (or without) creating the widget; it is unknown if the
 widget was not shown last pass or this one. Rust: `Context::read_response`.
*>
fn Response? Context.read_response(&self, Id id)
{
	WidgetRect w;
	if (try cur = self.widgets_cur.get(id))
	{
		w = *cur;
		if (!w.rect.is_positive())
		{
			if (try prev = self.widgets_prev.get(id)) w.rect = prev.rect;
		}
	}
	else
	{
		w = *self.widgets_prev.get(id)!;
	}
	return self.get_response(w);
}

<* The response of a registered widget, with the clicks of this pass (no side effects; Rust: `Context::get_response`). *>
fn Response Context.get_response(&self, WidgetRect w)
{
	Response r = { .ctx = self, .layer_id = w.layer_id, .id = w.id, .rect = w.rect, .interact_rect = w.interact_rect, .sense = w.sense, .enabled = w.enabled, .invisible_ = w.invisible };
	InteractionState* ia = &self.memory_.interaction;
	PointerState* p = &self.input_.pointer;
	// The widget rects are in the coordinates of their layer: so is the pointer here.
	Pos2? pointer = p.latest_pos();
	if (try pos = pointer) pointer = self.layer_pos_from_global(w.layer_id, pos);
	r.contains_pointer_ = self.hits.is_under_pointer(w.id); // Rust: `InteractionSnapshot::contains_pointer`
	r.highlighted_ = self.highlighted_this_pass.contains(w.id);
	if (!w.enabled) return r;
	// Space/Enter works like a primary click for e.g. a focused button (Rust: `Flags::FAKE_PRIMARY_CLICKED`).
	r.fake_primary_clicked_ = w.sense.click && self.memory_.has_focus(w.id)
		&& (self.input_.key_pressed(SPACE) || self.input_.key_pressed(ENTER));
	r.long_touched_ = w.sense.click && ia.long_touched_id == w.id;
	if (!ia.dragged_id.is_null())
	{
		r.hovered_ = ia.dragged_id == w.id;
	}
	else if (!ia.long_touched_id.is_null())
	{
		r.hovered_ = ia.long_touched_id == w.id;
	}
	else
	{
		r.hovered_ = self.hits.is_hovered(w.id); // Rust: `InteractionSnapshot::hovered`
	}
	r.dragged_ = w.sense.drag && ia.dragged_id == w.id;
	r.is_pointer_button_down_on_ = (ia.potential_click_id == w.id || ia.potential_drag_id == w.id) && p.primary_down();
	// Rust: the clicks of this pass's pointer events (as in `Context.interact`).
	if (w.sense.click && (ia.potential_click_id == w.id || ia.clicked_id == w.id) && p.primary_released() && p.clicked
		&& !p.has_moved_too_much_for_a_click)
	{
		r.clicked_[PointerButton.PRIMARY.ordinal] = true;
		r.double_clicked_ = p.double_clicked;
		r.triple_clicked_ = p.triple_clicked;
	}
	// Every other button clicks too (Rust: `Response::clicked_by`, e.g. `middle_clicked`).
	for (int i = 1; i < NUM_POINTER_BUTTONS; i++) // every button but PRIMARY
	{
		PointerButton b = PointerButton::from_ordinal(i);
		if (w.sense.click && ia.button_click_id[b.ordinal] == w.id && p.button_clicked(b)) r.clicked_[b.ordinal] = true;
	}
	// Rust: `interact_pointer_pos` is set while interacting, in the coordinates of the widget's layer.
	if (r.is_pointer_button_down_on_ || r.long_touched_ || r.clicked_[0] || r.dragged_)
	{
		if (try pos = pointer)
		{
			r.has_interact_pos = true;
			r.interact_pointer_pos_ = pos;
		}
	}
	return r;
}

<*
 The interact rects that could get pointer input in the last pass (enabled, interactive widgets on layers that
 allow interaction, in global coordinates), bottom layer first. Rust: `Context::interactive_rects_last_pass`.
*>
fn Rect[] Context.interactive_rects_last_pass(&self, Allocator allocator = tmem)
{
	LayerId[] layers = self.widgets_prev.layer_ids(tmem);
	// Sort by paint order (insertion sort: few layers).
	for (usz i = 1; i < layers.len; i++)
	{
		for (usz j = i; j > 0 && self.memory_.areas.compare_order(layers[j - 1], layers[j]) > 0; j--)
		{
			@swap(layers[j - 1], layers[j]);
		}
	}
	List{Rect} rects;
	rects.init(allocator);
	foreach (layer_id : layers)
	{
		if (!self.memory_.allows_interaction(layer_id)) continue;
		TSTransform? to_global = self.memory_.to_global.get(layer_id);
		foreach (&w : self.widgets_prev.list)
		{
			if (!w.layer_id.eq(layer_id) || !w.enabled || !w.sense.interactive()) continue;
			if (try t = to_global)
			{
				rects.push(t.mul_rect(w.interact_rect));
			}
			else
			{
				rects.push(w.interact_rect);
			}
		}
	}
	return rects.array_view();
}

<* Makes the `WidgetInfo` of a widget (Rust: `impl Fn() -> WidgetInfo`). *>
alias WidgetInfoFn = fn WidgetInfo(void* user);

<*
 Store the info of a widget (for the debug overlays; only made when `style.debug.show_interactive_widgets`).
 Rust: `Context::register_widget_info`.
*>
fn void Context.register_widget_info(&self, Id id, WidgetInfoFn make_info, void* user = null)
{
	if (self.keeps_widget_info(id)) self.widgets_cur.set_info(id, make_info(user));
}

// ---------------------------------------------------------------------------
// Widget infos (AccessKit itself is in accesskit.c3)

<* Are widget infos kept this pass (for AccessKit or the debug overlay)? *>
fn bool Context.wants_widget_info(&self) => self.accesskit_enabled_ || self.style.debug.show_interactive_widgets;

<*
 Is the info of the widget `id` kept this pass? Always for the debug overlay; with AccessKit only if the widget is
 visible, as invisible widgets are not exposed to accessibility (Rust: `Context::accesskit_node_builder` returns
 `None` for them).
*>
fn bool Context.keeps_widget_info(&self, Id id)
	=> self.style.debug.show_interactive_widgets || (self.accesskit_enabled_ && self.is_accesskit_visible(id));

<* Shorthand for `widget_info` with an info made up front (Rust: `response.widget_info(|| info)`). *>
fn void Response.widget_info_of(&self, WidgetInfo info) => self.widget_info(fn WidgetInfo(void* u) => *(WidgetInfo*)u, &info);

<*
 Warn (with a red frame and message on the debug layer) if `id` was already used this pass for a widget
 elsewhere; only if `Options.warn_on_id_clash`. Rust: `Context::check_for_id_clash`.
*>
fn void Context.check_for_id_clash(&self, Id id, Rect new_rect, String what)
{
	Rect? prev = self.pass_state_.used_ids.get(id);
	self.pass_state_.used_ids.set(id, new_rect);
	if (!self.memory_.options.warn_on_id_clash) return;
	if (catch prev) return;
	if (prev.expand(0.1f).contains_rect(new_rect) || new_rect.expand(0.1f).contains_rect(prev)) return;
	Color32 color = self.style.visuals.error_fg_color;
	Painter painter = self.debug_painter();
	painter.rect_stroke(prev, corner_radius::ZERO, { 1.0f, color }, OUTSIDE);
	painter.rect_stroke(new_rect, corner_radius::ZERO, { 1.0f, color }, OUTSIDE);
	String text = string::format(self.frame_alloc, "First use of %s ID %s", what, id.short_debug_format());
	painter.text(prev.left_top(), emath::LEFT_BOTTOM, text, font_id::monospace(12.0f), color);
	text = string::format(self.frame_alloc, "Double use of %s ID %s", what, id.short_debug_format());
	painter.text(new_rect.left_top(), emath::LEFT_BOTTOM, text, font_id::monospace(12.0f), color);
}

<*
 Do not warn about widgets changing id within `rect` this pass (e.g. a scrolled list); see
 `DebugOptions.warn_if_rect_changes_id` and `warn_if_rect_changes_id`. Rust: `Context::allow_widget_id_changes_in`.
*>
fn void Context.allow_widget_id_changes_in(&self, Rect rect) => self.pass_state_.widget_id_change_warning_exclusions.push(rect);

<* Same rect, comparing the bits of the floats (so NaN equals NaN). *>
fn bool same_rect_bits(Rect a, Rect b) @private
{
	return bitcast(a.min.x, uint) == bitcast(b.min.x, uint) && bitcast(a.min.y, uint) == bitcast(b.min.y, uint)
		&& bitcast(a.max.x, uint) == bitcast(b.max.x, uint) && bitcast(a.max.y, uint) == bitcast(b.max.y, uint);
}

<*
 Warn (and paint a red rectangle into `out_shapes`) when a rect that held a widget last pass now holds a widget with a
 different id, which is usually a sign of an unstable (e.g. auto-generated) id. Rects inside one of `exclusions`
 are not checked. Rust: `context::warn_if_rect_changes_id` (enabled with `DebugOptions.warn_if_rect_changes_id`).
*>
fn void warn_if_rect_changes_id(ClippedShapeList* out_shapes, WidgetRects* prev_widgets, WidgetRects* new_widgets, Rect[] exclusions)
{
	foreach (layer : new_widgets.layers(tmem))
	{
		LayerId layer_id = layer.layer_id;
		WidgetRect[] prev_layer = prev_widgets.get_layer(layer_id, tmem);
		WidgetRect[] new_layer = layer.widgets;
		foreach (i, &first : new_layer)
		{
			Rect rect = first.rect;
			// Each distinct rect once:
			bool seen = false;
			for (sz j = 0; j < i; j++) if (same_rect_bits(new_layer[j].rect, rect)) seen = true;
			if (seen) continue;

			bool excluded = false;
			foreach (exclusion : exclusions) if (exclusion.contains_rect(rect)) excluded = true;
			if (excluded) continue;

			bool any_prev = false; // this rect existed in the previous pass
			bool same_id = false; // at least one id stayed the same
			bool all_prev_still_exist = true; // all previous ids still exist on the layer (at other rects)
			bool same_parent = false; // at least one widget has the same parent_id in both passes
			foreach (&pw : prev_layer)
			{
				if (!same_rect_bits(pw.rect, rect)) continue;
				any_prev = true;
				if (!new_widgets.contains(pw.id)) all_prev_still_exist = false;
				foreach (&nw : new_layer)
				{
					if (!same_rect_bits(nw.rect, rect)) continue;
					if (nw.id == pw.id) same_id = true;
					if (nw.parent_id == pw.parent_id) same_parent = true;
				}
			}
			if (!any_prev || same_id || all_prev_still_exist) continue;

			// A new id at this rect that existed elsewhere last pass, whose previous rect is now empty: a widget
			// genuinely moved into a vacated position. (An automatic id shift leaves every old rect filled.)
			bool moved_into_vacated_rect = false;
			foreach (&nw : new_layer)
			{
				if (!same_rect_bits(nw.rect, rect)) continue;
				WidgetRect*? prev_w = prev_widgets.get(nw.id);
				if (catch prev_w) continue;
				if (!prev_w.layer_id.eq(layer_id))
				{
					moved_into_vacated_rect = true;
					continue;
				}
				bool occupied = false;
				foreach (&other : new_layer) if (same_rect_bits(other.rect, prev_w.rect)) occupied = true;
				if (!occupied) moved_into_vacated_rect = true;
			}
			if (moved_into_vacated_rect) continue;

			// If all parent ids changed too, this is a cascading id shift, not a widget bug.
			if (!same_parent) continue;

			io::eprintfn("egui: widget rect %s changed id between passes", rect);
			out_shapes.push(clipped_shape::new(rect::EVERYTHING,
				shape::rect_stroke(rect, corner_radius::ZERO, stroke::new(2.0f, color32::RED), StrokeKind.OUTSIDE)));
		}
	}
}
