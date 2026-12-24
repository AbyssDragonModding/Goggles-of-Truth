<*
 Segmented control: a row of joined toggle buttons of which exactly one is selected, like the segmented controls
 of iOS and macOS. Use it to switch between a few views or modes.

 C3 extension (not in egui).

 ``` text
  ╭──────────┬══════════┬──────────╮
  │   Day    ║▓▓ Week ▓▓║  Month   │
  ╰──────────┴══════════┴──────────╯
 ```

 One rounded frame holds all segments, separated by thin dividers that hide next to the selected one. The selected
 segment gets the selection fill, which slides to a newly picked segment. Hovered and pressed segments are
 highlighted. A focused segment moves the selection with the Left / Right arrow keys (skipping disabled segments).
 To screen readers the control is a radio group of radio buttons.

 ## Example:
 ```
 usz mode;   // in your app state
 ui.segmented_control(&mode, { "Day", "Week", "Month" });

 SegmentItem[3] items = { segment_item::new("List").icon("☰"), segment_item::new("Grid").icon("▦"),
                          segment_item::new("Map").enabled(false) };
 if (ui.add(&&segmented_control::new(&mode, &items).fill_width()).changed()) ...;
 ```

 Styling framework (C3 extension): the frame is a `segmented` (a sub-kind of `frame`, with the class `.segmented`),
 each segment a `segment` (a sub-kind of `selectable`, with the class `.segment`; `:hover`, `:active`, `:focus`,
 `:disabled`, `:selected`) and the sliding indicator a `segment_indicator` (a sub-kind of `selectable`, with the
 classes `.segment` and `.segment_indicator`; always `:selected`). Rules on the base kinds and classes still apply.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* One segment of a `SegmentedControl`: a label, an optional icon glyph, and whether it can be picked. C3 extension (not in egui). *>
struct SegmentItem
{
	<* The text of the segment (borrowed). *>
	String label;
	<* A text glyph (an emoji or icon font character) shown before the label; empty for none (borrowed). *>
	String icon_;
	<* A disabled segment is greyed out and can't be selected by clicks or arrow keys. *>
	bool disabled_;
}

<* Show a text glyph (an emoji or icon font character) before the label. C3 extension (not in egui). *>
fn SegmentItem SegmentItem.icon(self, String icon) { self.icon_ = icon; return self; }
<* Can the segment be picked? Default `true`. C3 extension (not in egui). *>
fn SegmentItem SegmentItem.enabled(self, bool enabled) { self.disabled_ = !enabled; return self; }
<* Is the segment greyed out (can't be picked)? Default `false`. C3 extension (not in egui). *>
fn bool SegmentItem.is_enabled(&self) => !self.disabled_;

<*
 A row of joined toggle buttons where exactly one is selected. C3 extension (not in egui); see the module docs.

 `*selected` is the index of the selected item; an index past the end shows no selection until a segment is picked.
*>
struct SegmentedControl (Widget)
{
	<* The index of the selected item, changed when the user picks another segment. *>
	usz* selected;
	<* The segments (borrowed, must live until the widget is shown). *>
	SegmentItem[] items;
	<* Share all the available width between the segments. *>
	bool fill_width_;
	<* The narrowest a segment may be (points). *>
	float min_segment_width_;
	<* The name of the radio group for screen readers (borrowed); empty for none. *>
	String accessible_name_;
}

<* Share the available width equally between the segments (they never get narrower than their content). C3 extension (not in egui). *>
fn SegmentedControl SegmentedControl.fill_width(self, bool fill = true) { self.fill_width_ = fill; return self; }
<* The narrowest a segment may be, in points. All segments are as wide as the widest one. C3 extension (not in egui). *>
fn SegmentedControl SegmentedControl.min_segment_width(self, float width) { self.min_segment_width_ = width; return self; }
<* Name the control (its radio group) for screen readers. C3 extension (not in egui). *>
fn SegmentedControl SegmentedControl.accessible_name(self, String name) { self.accessible_name_ = name; return self; }

<*
 The index of the enabled item next to `from` in direction `step` (-1 or +1), skipping disabled items.
 @return? NOT_FOUND : "if there is no enabled item that way"
*>
fn usz? SegmentedControl.step_from(&self, usz from, int step) @private
{
	sz i = (sz)from + step;
	while (i >= 0 && i < (sz)self.items.len)
	{
		if (!self.items[i].disabled_) return (usz)i;
		i += step;
	}
	return NOT_FOUND~;
}

<* The text a segment shows: the icon and the label. Frame allocated. *>
fn String SegmentItem.display_text(&self, Allocator allocator) @private
{
	if (!self.icon_.len) return self.label;
	if (!self.label.len) return self.icon_;
	return string::format(allocator, "%s %s", self.icon_, self.label);
}

<*
 Show the control. The response covers the whole control: `changed()` is set when the selection changed (by a click
 or an arrow key), `clicked()` / `hovered()` when any segment was.
*>
fn Response SegmentedControl.ui(&self, Ui* ui) @dynamic
{
	Context* ctx = ui.ctx;
	Allocator frame = ctx.frame_allocator();
	usz n = self.items.len;
	Vec2 pad = ui.style.spacing.button_padding;
	pad.x = math::max(pad.x, 8.0f);
	pad.y = math::max(pad.y, 2.0f);

	// 1. Size: all segments are as wide as the widest content (or `min_segment_width`), or share the available width.
	Galley*[] galleys = alloc::new_array(frame, Galley*, (sz)n);
	float seg_w = self.min_segment_width_;
	float content_h = 0;
	TextWrapMode extend = EXTEND;
	foreach (usz i, &item : self.items)
	{
		WidgetText text = widget_text::from_str(item.display_text(frame));
		galleys[i] = text.into_galley(ui, &extend, float::inf, font_selection::from_style(BUTTON));
		Vec2 size = galleys[i].size();
		seg_w = math::max(seg_w, size.x + 2 * pad.x);
		content_h = math::max(content_h, size.y);
	}
	if (self.fill_width_ && n > 0 && !ui.is_sizing_pass())
	{
		float avail = ui.available_size_before_wrap().x;
		if (math::is_finite(avail)) seg_w = math::max(seg_w, avail / (float)n);
	}
	float height = math::max(ui.style.spacing.interact_size.y, content_h + 2 * pad.y);
	Rect rect;
	Response response = ui.allocate_exact_size({ seg_w * (float)n, height }, SENSE_HOVER, &rect);

	// 2. Interact: one clickable widget per segment, in a radio group Ui.
	UiBuilder group = ui_builder::new().max_rect(rect).layout(layout::left_to_right(CENTER)).accessibility_role(RADIO_GROUP);
	if (self.accessible_name_.len) group = group.accessibility_label(self.accessible_name_);
	Ui group_ui = ui.new_child(group);
	Response[] segs = alloc::new_array(frame, Response, (sz)n);
	foreach (usz i, &item : self.items)
	{
		Rect seg_rect = rect::from_min_size({ rect.min.x + seg_w * (float)i, rect.min.y }, { seg_w, height });
		bool enabled = group_ui.enabled;
		group_ui.enabled = enabled && !item.disabled_;
		segs[i] = group_ui.interact(seg_rect, response.id.with_int(i), SENSE_CLICK);
		group_ui.enabled = enabled;
	}
	usz old = *self.selected;
	foreach (usz i, &seg : segs)
	{
		if (seg.clicked() && !self.items[i].disabled_) *self.selected = i;
	}

	// 3. Keyboard: the arrow keys move the selection (and the focus) from the focused segment.
	foreach (usz i, &seg : segs)
	{
		if (!seg.has_focus()) continue;
		Memory* memory = ctx.memory();
		memory.set_focus_lock_filter(seg.id, { .horizontal_arrows = true });
		InputState* input = ctx.input();
		sz steps = (sz)input.num_presses(ARROW_RIGHT) - (sz)input.num_presses(ARROW_LEFT);
		usz at = i;
		while (steps != 0)
		{
			usz? next = self.step_from(at, steps > 0 ? 1 : -1);
			if (catch next) break;
			at = next;
			steps += steps > 0 ? -1 : 1;
		}
		if (at != i)
		{
			*self.selected = at;
			memory.request_focus(segs[at].id);
		}
		break;
	}
	usz sel = *self.selected;
	foreach (&seg : segs) response = response.union_(*seg);
	if (sel != old) response.mark_changed();

	if (ctx.wants_widget_info())
	{
		foreach (usz i, &seg : segs)
		{
			seg.widget_info_of(widget_info::selected(RADIO_BUTTON, ui.is_enabled() && !self.items[i].disabled_, i == sel, self.items[i].label));
		}
	}

	// 4. Paint.
	if (!ui.is_rect_visible(rect)) return response;
	Painter* painter = &ui.painter;
	Visuals* vis = &ui.style.visuals;
	ClassName[1] frame_class = { "segmented" };
	ClassName[1] seg_class = { "segment" };
	ClassName[2] indicator_class = { "segment", "segment_indicator" };

	// The frame.
	WidgetVisuals fv = vis.widgets.inactive;
	fv.bg_stroke = vis.widgets.noninteractive.bg_stroke;
	WidgetLook* frame_look = ui.style_look(SEGMENTED, response.id, &fv, &frame_class);
	CornerRadius cr = fv.corner_radius;
	if (!ui.paint_styled(frame_look, rect)) painter.rect(rect, cr, fv.weak_bg_fill, fv.bg_stroke, INSIDE);
	float inset = math::max(fv.bg_stroke.width, 1.0f) + 1.0f;
	CornerRadius inner_cr = corner_radius::from(math::max(cr.average() - inset, 0.0f));

	// Hover / press highlights of the segments not selected, and the text colors.
	WidgetVisuals[] seg_vis = alloc::new_array(frame, WidgetVisuals, (sz)n);
	foreach (usz i, &seg : segs)
	{
		bool is_sel = i == sel;
		seg_vis[i] = ui.style.interact_selectable(seg, false);
		bool seg_enabled = !self.items[i].disabled_ && ui.is_enabled();
		if (!seg_enabled) seg_vis[i] = vis.widgets.noninteractive;
		if (seg_enabled && is_sel) seg_vis[i].fg_stroke.color = vis.selection.stroke.color;  // the text over the indicator
		WidgetLook* look = ui.style_widget(SEGMENT, seg, &seg_vis[i], &seg_class, { .selected = is_sel });
		if (is_sel || self.items[i].disabled_ || !(seg.hovered() || seg.is_pointer_button_down_on())) continue;
		Rect hl = seg.rect.shrink(inset);
		if (!ui.paint_styled(look, hl)) painter.rect_filled(hl, inner_cr, seg_vis[i].weak_bg_fill);
	}

	// The selection indicator slides to the selected segment.
	float pos = -1.0f;
	if (sel < n)
	{
		pos = ctx.animate_value_with_time(response.id.with("segmented_pos"), (float)sel, ui.style.animation_time);
		WidgetVisuals iv = ui.style.interact_selectable(&segs[sel], true);
		WidgetLook* look = ui.style_look(SEGMENT_INDICATOR, response.id.with("segment_indicator"), &iv, &indicator_class, { .selected = true });
		Rect ind = rect::from_min_size({ rect.min.x + seg_w * pos, rect.min.y }, { seg_w, height }).shrink(inset);
		if (!ui.paint_styled(look, ind)) painter.rect_filled(ind, inner_cr, iv.bg_fill);
	}

	// Dividers, hidden next to the selection.
	Stroke divider = vis.widgets.noninteractive.bg_stroke;
	divider.width = math::max(divider.width, 1.0f);
	for (usz k = 1; k < n; k++)
	{
		float alpha = 1.0f;
		if (pos >= 0) alpha = math::clamp(math::min(math::abs(pos - (float)(k - 1)), math::abs(pos - (float)k)), 0.0f, 1.0f);
		if (alpha <= 0) continue;
		float x = rect.min.x + seg_w * (float)k;
		Stroke s = { divider.width, divider.color.gamma_multiply(alpha) };
		painter.vline(x, { rect.min.y + height * 0.25f, rect.max.y - height * 0.25f }, s);
	}

	// Labels: the selection's text color (a stylesheet's `segment:selected` color) as the indicator passes over a segment.
	Color32 selected_color = sel < n ? seg_vis[sel].text_color() : vis.selection.stroke.color;
	foreach (usz i, &seg : segs)
	{
		Color32 color = seg_vis[i].text_color();
		if (pos >= 0 && !self.items[i].disabled_)
		{
			float t = math::clamp(1.0f - math::abs(pos - (float)i), 0.0f, 1.0f);
			if (t > 0) color = color.lerp_to_gamma(selected_color, t);
		}
		Vec2 size = galleys[i].size();
		Pos2 at = seg.rect.center() - size * 0.5f;
		painter.galley(math::round(at), galleys[i], color);
		if (seg.has_focus()) painter.rect_stroke(seg.rect.shrink(inset * 0.5f), inner_cr, vis.selection.stroke, INSIDE);
	}
	return response;
}

<* Constructors of `SegmentedControl` (C3 extension (not in egui)). *>
module egui::segmented_control;
import egui;

<*
 A segmented control showing `items`, with `*selected` the index of the selected one. C3 extension (not in egui).

 @param [&inout] selected : "The index of the selected item"
*>
fn SegmentedControl new(usz* selected, SegmentItem[] items) => { .selected = selected, .items = items, .min_segment_width_ = 0 };

<*
 A segmented control of plain text labels; the items are allocated with `allocator`. C3 extension (not in egui).

 @param [&inout] selected : "The index of the selected item"
*>
fn SegmentedControl from_labels(usz* selected, String[] labels, Allocator allocator = tmem)
{
	SegmentItem[] items = alloc::new_array(allocator, SegmentItem, (sz)labels.len);
	foreach (usz i, label : labels) items[i] = segment_item::new(label);
	return new(selected, items);
}

<* Constructors of `SegmentItem` (C3 extension (not in egui)). *>
module egui::segment_item;
import egui;

<* A segment showing `label` (borrowed). C3 extension (not in egui). *>
fn SegmentItem new(String label) => { .label = label };

module egui;

<*
 Show a segmented control of plain text labels, with `*selected` the index of the selected one; the same as
 `ui.add(&&segmented_control::from_labels(selected, labels, ...))`. C3 extension (not in egui).

 @param [&inout] selected : "The index of the selected item"
*>
fn Response Ui.segmented_control(&self, usz* selected, String[] labels)
	=> segmented_control::from_labels(selected, labels, self.ctx.frame_allocator()).ui(self);
