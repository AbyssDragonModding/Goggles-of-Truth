<*
 Tooltips (egui/src/containers/tooltip.rs): a popup of kind TOOLTIP next to a widget or the pointer.

   tooltip::for_enabled(&response).show(fn (Ui* ui, void* d) { ui.label("Explanation"); });
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* A tooltip of a widget. Rust: `egui::Tooltip`. *>
struct Tooltip
{
	Popup popup;  // the underlying popup (Rust: pub field `popup`)
	<* The layer of the parent widget. *>
	LayerId parent_layer;
	<* The id of the widget that owns this tooltip. *>
	Id parent_widget;
}

<* Show the tooltip at the pointer position. Rust: `Tooltip::at_pointer`. *>
fn Tooltip Tooltip.at_pointer(self) { self.popup = self.popup.at_pointer(); return self; }
<* Set the gap between the tooltip and the anchor. The constructors use 4.0 (Rust documents 5.0). Rust: `Tooltip::gap`. *>
fn Tooltip Tooltip.gap(self, float gap) { self.popup = self.popup.gap(gap); return self; }
<* Set the layout of the tooltip. Rust: `Tooltip::layout`. *>
fn Tooltip Tooltip.layout(self, Layout layout) { self.popup = self.popup.layout(layout); return self; }
<* Name the tooltip in the accessibility tree; see `Area.accessible_name`. Rust: `Tooltip::accessible_name`. *>
fn Tooltip Tooltip.accessible_name(self, String name) { self.popup = self.popup.accessible_name(name); return self; }
<* Set the width of the tooltip. Rust: `Tooltip::width`. *>
fn Tooltip Tooltip.width(self, float width) { self.popup = self.popup.width(width); return self; }

struct TooltipCall @private
{
	UiFn add_contents;
	void* user;
}

<*
 Show the tooltip if it is open; tooltips of the same widget stack below each other. Rust: `Tooltip::show`.
 @return? POPUP_CLOSED
*>
fn InnerResponse? Tooltip.show(&self, UiFn add_contents, void* user = null) @maydiscard
{
	Popup popup = self.popup;
	if (!popup.is_open()) return POPUP_CLOSED~;
	Context* ctx = popup.ctx;
	Rect rect = popup.get_anchor_rect() ?? POPUP_CLOSED~!;
	bool is_inspecting = ctx.is_inspecting_widgets();
	if (is_inspecting)
	{
		// Keep the tooltip where it is, so it can be inspected.
		Id anchor_id = self.parent_widget.with("tooltip_anchor");
		Rect* prev = ctx.data().get(anchor_id, Rect);
		if (tooltip::was_tooltip_open_last_frame(ctx, self.parent_widget) && prev) rect = *prev;
		*ctx.data().get_or_default(anchor_id, Rect) = rect;
	}

	PassState* fs = &ctx.pass_state_;
	PerLayerState* layer = fs.layer(self.parent_layer);
	layer.has_widget_with_tooltip = true;
	layer.widget_with_tooltip = self.parent_widget;
	remember_widget_with_tooltip(ctx, self.parent_layer, self.parent_widget);
	PerWidgetTooltipState state = fs.tooltips.widget_tooltips.get(self.parent_widget) ?? (PerWidgetTooltipState){ rect, 0 };

	Id tooltip_area_id = tooltip::tooltip_id(self.parent_widget, state.tooltip_count);
	bool interactable = had_interactive_widgets(ctx, tooltip_area_id) || is_inspecting;
	popup = popup.anchor(popup_anchor::parent_rect(state.bounding_rect)).id(tooltip_area_id).interactable(interactable);
	TooltipCall call = { add_contents, user };
	InnerResponse? response = popup.show(fn (Ui* ui, void* data) {
		TooltipCall* c = data;
		ui.style.interaction.selectable_labels = false;
		c.add_contents(ui, c.user);
	}, &call);
	if (try r = response)
	{
		state.tooltip_count++;
		state.bounding_rect = state.bounding_rect.union_(r.response.rect);
		fs.tooltips.widget_tooltips.set(self.parent_widget, state);
		*ctx.data().get_or_default(when_was_a_tooltip_last_shown_id(), double) = ctx.input().time;
		return { user, r.response };
	}
	return response;
}

<* Data key of the time a tooltip was last shown. *>
fn Id when_was_a_tooltip_last_shown_id() => id::new("when_was_a_toolip_last_shown");

<* Which widget of a layer showed a tooltip, and in which pass (Rust reads `prev_pass_state`). *>
struct LayerTooltipRecord @private
{
	ulong pass_nr;
	Id widget;
}

fn Id layer_record_id(LayerId layer, String salt) => layer.id.with_int((ulong)layer.order.ordinal).with(salt);

fn void remember_widget_with_tooltip(Context* ctx, LayerId layer, Id widget)
{
	LayerTooltipRecord* r = ctx.data().get_or_default(layer_record_id(layer, "__widget_with_tooltip"), LayerTooltipRecord);
	*r = { ctx.cumulative_pass_nr(), widget };
}

<* The widget of `layer` that showed a tooltip last pass. *>
fn Id? prev_pass_widget_with_tooltip(Context* ctx, LayerId layer)
{
	LayerTooltipRecord* r = ctx.data().get(layer_record_id(layer, "__widget_with_tooltip"), LayerTooltipRecord);
	if (!r || r.pass_nr + 1 != ctx.cumulative_pass_nr()) return NOT_FOUND~;
	return r.widget;
}

<* Remember that a popup was open on `layer` this pass (Rust: `PerLayerState::open_popups` of the previous pass). *>
fn void remember_open_popup_on_layer(Context* ctx, LayerId layer)
{
	*ctx.data().get_or_default(layer_record_id(layer, "__open_popup_pass"), ulong) = ctx.cumulative_pass_nr();
}

fn bool prev_pass_had_open_popups(Context* ctx, LayerId layer)
{
	ulong* pass = ctx.data().get(layer_record_id(layer, "__open_popup_pass"), ulong);
	return pass && *pass + 1 >= ctx.cumulative_pass_nr();
}

<*
 Did this tooltip contain anything the user can interact with, last pass? Most tooltips are just text. Those
 should not react to the pointer at all, or they would steal the hover from the widget they belong to.
 Rust: `Tooltip::had_interactive_widgets` (private).
*>
fn bool had_interactive_widgets(Context* ctx, Id tooltip_id)
{
	foreach (w : ctx.widgets_prev.get_layer({ TOOLTIP, tooltip_id }))
	{
		if (w.enabled && w.sense.interactive()) return true;
	}
	return false;
}

<* Is `widget` (transitively) inside of the `Ui` with the id `ancestor`? Rust: `tooltip::is_descendant_of` (private). *>
fn bool tooltip_is_descendant_of(WidgetRects* widgets, Id widget, Id ancestor)
{
	Id id = widget;
	for (int i = 0; i < 1000; i++)
	{
		WidgetRect*? w = widgets.get(id);
		if (catch w) return false;
		if (w.parent_id == ancestor) return true;
		if (w.parent_id == id || w.parent_id.is_null()) return false;
		id = w.parent_id;
	}
	return false;
}

<* Is any widget inside of the `Ui` with the id `container` hovered? Rust: `Tooltip::is_child_hovered` (private). *>
fn bool tooltip_is_child_hovered(Context* ctx, Id container)
{
	foreach (id : ctx.snapshot_interaction().hovered)
	{
		if (tooltip_is_descendant_of(&ctx.widgets_cur, id, container)) return true;
	}
	return false;
}

// ---------------------------------------------------------------------------
// Response tooltips

<*
 Always show this tooltip, even if disabled and the user isn't hovering it. This can be used to give attention
 to a widget during a tutorial. Rust: `Response::show_tooltip_text`.
*>
fn void Response.show_tooltip_text(&self, String text)
{
	self.show_tooltip_ui(fn (Ui* ui, void* t) { ui.label(*(String*)t); }, &text);
}

<*
 Always show this tooltip, even if disabled and the user isn't hovering it (below the widget, as a popup of kind
 `TOOLTIP`). This can be used to give attention to a widget during a tutorial. Rust: `Response::show_tooltip_ui`.
*>
fn void Response.show_tooltip_ui(&self, UiFn add_contents, void* user = null)
{
	(void)popup::from_response(self).kind(TOOLTIP).show(add_contents, user);
}

<* Constructors and associated functions of `Tooltip` (Rust: `Tooltip::...`). *>
module egui::tooltip;
import egui, emath, std::math @norecurse;

<* Show a tooltip that is always open (until changed through `popup`). Rust: `Tooltip::always_open`. *>
fn Tooltip always_open(Context* ctx, LayerId parent_layer, Id parent_widget, PopupAnchor anchor)
{
	float width = ctx.style.spacing.tooltip_width;
	return {
		.popup = popup::new(parent_widget, ctx, anchor, parent_layer)
			.anchor_widget(parent_widget).kind(TOOLTIP).gap(4.0f).width(width).sense(egui::SENSE_HOVER),
		.parent_layer = parent_layer,
		.parent_widget = parent_widget,
	};
}

<*
 Show a tooltip for a widget (below it). Always open (as long as this function is called): use `for_enabled` /
 `for_disabled` for hover tooltips. Rust: `Tooltip::for_widget`.
*>
fn Tooltip for_widget(Response* response)
{
	Popup p = popup::from_response(response).kind(TOOLTIP).gap(4.0f)
		.width(response.ctx.style.spacing.tooltip_width).sense(egui::SENSE_HOVER);
	return { p, response.layer_id, response.id };
}

<* Show a tooltip when hovering an enabled widget (long enough). Rust: `Tooltip::for_enabled`. *>
fn Tooltip for_enabled(Response* response)
{
	Tooltip t = for_widget(response);
	t.popup = t.popup.open(response.enabled && should_show_tooltip(response, true));
	return t;
}

<* Show a tooltip when hovering a disabled widget (long enough). Rust: `Tooltip::for_disabled`. *>
fn Tooltip for_disabled(Response* response)
{
	Tooltip t = for_widget(response);
	t.popup = t.popup.open(!response.enabled && should_show_tooltip(response, true));
	return t;
}

<* Seconds since a tooltip was last shown (infinity if never). Rust: `Tooltip::seconds_since_last_tooltip`. *>
fn float seconds_since_last_tooltip(Context* ctx)
{
	double* when = ctx.data().get(egui::when_was_a_tooltip_last_shown_id(), double);
	if (!when) return float::inf;
	return (float)(ctx.input().time - *when);
}

<* What is the id of the next tooltip for this widget (this pass)? Rust: `Tooltip::next_tooltip_id`. *>
fn Id next_tooltip_id(Context* ctx, Id widget_id)
{
	PerWidgetTooltipState? st = ctx.pass_state_.tooltips.widget_tooltips.get(widget_id);
	return tooltip_id(widget_id, @ok(st) ? st!!.tooltip_count : 0);
}

<* The id of the `tooltip_count`-th tooltip of a widget. Rust: `Tooltip::tooltip_id`. *>
fn Id tooltip_id(Id widget_id, usz tooltip_count) => widget_id.with_int(tooltip_count);

<*
 Should we show a tooltip for this response? Checks that it is hovered long enough, no other tooltip or
 popup is in the way, ... The argument `allow_interactive_tooltip` controls whether the mouse can interact with
 a tooltip that contains interactive widgets (it stays open while the pointer moves towards it).
 Rust: `Tooltip::should_show_tooltip`.
*>
fn bool should_show_tooltip(Response* response, bool allow_interactive_tooltip)
{
	Context* ctx = response.ctx;
	if (ctx.memory().everything_is_visible()) return true;
	if (ctx.is_inspecting_widgets() && response.is_tooltip_open()) return true;

	if (try layer = ctx.pass_state_.layers.get(response.layer_id))
	{
		if (layer.has_widget_with_tooltip && layer.widget_with_tooltip != response.id) return false;
	}
	if (egui::prev_pass_had_open_popups(ctx, response.layer_id)) return false;

	Style* style = &ctx.style;
	float tooltip_delay = style.interaction.tooltip_delay;
	float tooltip_grace_time = style.interaction.tooltip_grace_time;
	InputState* input = ctx.input();
	float time_since_last_scroll = input.time_since_last_scroll();
	float time_since_last_click = input.pointer.time_since_last_click();
	float time_since_last_pointer_movement = input.pointer.time_since_last_movement();
	Pos2? pointer_pos = input.pointer.hover_pos();
	Vec2 pointer_dir = input.pointer.direction();

	if (time_since_last_scroll < tooltip_delay)
	{
		ctx.request_repaint_after_secs(tooltip_delay - time_since_last_scroll);
		return false;
	}

	bool is_our_tooltip_open = response.is_tooltip_open();
	if (is_our_tooltip_open)
	{
		Id tid = next_tooltip_id(ctx, response.id);
		if (allow_interactive_tooltip && egui::had_interactive_widgets(ctx, tid))
		{
			if (try area = area_state::load(ctx, tid))
			{
				Rect rect = area.rect();
				if (try pos = pointer_pos)
				{
					if (rect.contains(pos)) return true;  // hovering interactive tooltip
					if (pointer_dir != vec2::ZERO && rect.intersects_ray(pos, pointer_dir.normalized())) return true;
				}
			}
		}
	}

	bool clicked_more_recently_than_moved = time_since_last_click < time_since_last_pointer_movement + 0.1f;
	if (clicked_more_recently_than_moved) return false;

	if (is_our_tooltip_open)
	{
		if (try pos = pointer_pos && response.rect.contains(pos)) return true;
	}

	if (try already_open = egui::prev_pass_widget_with_tooltip(ctx, response.layer_id))
	{
		if (already_open != response.id && !egui::tooltip_is_descendant_of(&ctx.widgets_cur, response.id, already_open)) return false;
	}

	if (response.enabled)
	{
		bool hovered = response.hovered() || (response.container_contains_pointer() && egui::tooltip_is_child_hovered(ctx, response.id));
		if (!hovered || !input.pointer.has_pointer()) return false;
	}
	else if (!ctx.rect_contains_pointer(response.layer_id, response.rect))
	{
		return false;
	}

	bool tooltip_was_recently_shown = seconds_since_last_tooltip(ctx) < tooltip_grace_time;
	if (!tooltip_was_recently_shown && !is_our_tooltip_open)
	{
		if (style.interaction.show_tooltips_only_when_still && !(input.pointer.is_still() && !input.is_scrolling()))
		{
			ctx.request_repaint();
			return false;
		}
		float time_since_last_interaction = math::min(time_since_last_scroll, math::min(time_since_last_pointer_movement, time_since_last_click));
		float time_til_tooltip = tooltip_delay - time_since_last_interaction;
		if (0.0f < time_til_tooltip)
		{
			ctx.request_repaint_after_secs(time_til_tooltip);
			return false;
		}
	}

	if (input.pointer.any_down() && input.pointer.has_moved_too_much_for_a_click) return false;
	return true;
}

<* Was this (the widget's first) tooltip visible last frame? Rust: `Tooltip::was_tooltip_open_last_frame`. *>
fn bool was_tooltip_open_last_frame(Context* ctx, Id widget_id)
	=> ctx.memory().areas.visible_last_frame({ TOOLTIP, tooltip_id(widget_id, 0) });
