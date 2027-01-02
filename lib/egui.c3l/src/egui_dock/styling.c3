<*
 egui_dock and the styling framework (a C3 extension; Rust's egui_dock has no stylesheets).

 With a stylesheet installed in the `Context` (`Context.set_style_sheet` / `use_theme`), `DockArea.show_inside`
 lays the rules for the dock kinds (`dock_tab`, `dock_tab_bar`, `dock_tab_body`, `dock_separator`, `dock_overlay`
 and `dock_button`; see `egui::WidgetKind`) over its `egui_dock::Style` with `Style.apply_style_sheet`: the explicit
 `Style` is the base and the sheet overrides it, field by field. Only the properties a rule sets change a field, so
 with no stylesheet, or no matching rules, the dock looks and lays out exactly as its `Style` says.

 What a `Style` cannot hold (gradients, shadows, per-side borders, outlines, transitions, padding on four sides,
 fonts) is read where the tab bar, the tabs and the tab bodies are painted (`leaf.c3`), and painted with the
 styling framework's painter (`WidgetLook`).

 | rule                                    | `egui_dock::Style` field                                   |
 | :-------------------------------------- | :--------------------------------------------------------- |
 | `dock_tab` (no state)                   | `tab.inactive`                                             |
 | `dock_tab:hover`                        | `tab.hovered`                                              |
 | `dock_tab:selected`                     | `tab.active`                                               |
 | `dock_tab:selected:focus`               | `tab.focused`, `tab.active_with_kb_focus`, `tab.focused_with_kb_focus` |
 | `dock_tab:focus`                        | `tab.inactive_with_kb_focus`                               |
 | ... `background` / `color` / `border-color` / corner radii | `bg_fill` / `text_color` / `outline_color` / `corner_radius` |
 | `dock_tab` `min-width`, `margin-left` + `margin-right` | `tab.minimum_width`, `tab.spacing`              |
 | `dock_tab_bar` `background`, corner radii, `border-bottom-color`, `padding`, `height`, `gap` | `tab_bar.bg_fill`, `corner_radius`, `hline_color`, `inner_margin`, `height`, `tab.spacing` |
 | `dock_tab_body` `background`, `border`, corner radii, `padding` | `tab.tab_body.bg_fill`, `stroke`, `corner_radius`, `inner_margin` |
 | `dock_separator` `background` (`:hover`, `:active`), `width` | `separator.color_idle` (`color_hovered`, `color_dragged`), `width` |
 | `dock_overlay` `background`, `color`, `border`, `outline-width` | `overlay.selection_color`, `button_color`, `button_border_stroke`, `selection_stroke_width` |
 | `dock_overlay:hover` `background`, `border`, corner radii, `expansion` | `overlay.hovered_leaf_highlight` |
 | `dock_button.<class>` `color` (`:hover` `color`, `:hover` `background`, `border-left-color`) | `buttons.<class>_color` (`_active_color`, `_bg_fill`, `_border_color`) |
*>
module egui_dock;
import egui, emath, ecolor, epaint, std::math @norecurse;

<* The padding around a tab title when no rule sets it (Rust: the fixed `x_spacing` of `tab_title`). *>
const float TAB_TITLE_PADDING = 8.0f;

<*
 Lay the installed stylesheet's dock rules over this style (see the module docs). Does nothing without a
 stylesheet. `ui` is the Ui the dock area is shown in (its ancestors take part in the selectors).
*>
fn void egui_dock::Style.apply_style_sheet(&self, Ui* ui)
{
	if (!ui.ctx.has_style_sheet()) return;

	// Tabs, by state.
	StyleProps* base = ui.style_props(DOCK_TAB);
	apply_tab_props(&self.tab.inactive, base);
	apply_tab_props(&self.tab.hovered, ui.style_props(DOCK_TAB, {}, { .hovered = true }));
	StyleProps* selected = ui.style_props(DOCK_TAB, {}, { .selected = true });
	apply_tab_props(&self.tab.active, selected);
	StyleProps* focused = ui.style_props(DOCK_TAB, {}, { .selected = true, .focused = true });
	apply_tab_props(&self.tab.focused, focused);
	apply_tab_props(&self.tab.active_with_kb_focus, focused);
	apply_tab_props(&self.tab.focused_with_kb_focus, focused);
	apply_tab_props(&self.tab.inactive_with_kb_focus, ui.style_props(DOCK_TAB, {}, { .focused = true }));
	if (base.has(MIN_WIDTH))
	{
		self.tab.has_minimum_width = true;
		self.tab.minimum_width = base.min_width;
	}
	if (base.has(MARGIN_LEFT) || base.has(MARGIN_RIGHT))
	{
		self.tab.spacing = (base.has(MARGIN_LEFT) ? base.margin[3] : 0.0f) + (base.has(MARGIN_RIGHT) ? base.margin[1] : 0.0f);
	}

	// The tab bar. A tab title's vertical padding defaults to what the unstyled bar leaves around the title font.
	float default_pad = math::max(0.0f, (self.tab_bar.height - (float)self.tab_bar.inner_margin.top - (float)self.tab_bar.inner_margin.bottom
		- ui.ctx.fonts().row_height(ui.style.text_style_font(BUTTON))) * 0.5f);
	StyleProps* bar = ui.style_props(DOCK_TAB_BAR);
	if (bar.has(BACKGROUND)) self.tab_bar.bg_fill = bar.background.average_color();
	self.tab_bar.corner_radius = corner_radius_or(bar, self.tab_bar.corner_radius);
	if (bar.has(BORDER_BOTTOM_COLOR)) self.tab_bar.hline_color = bar.border_color[2];
	self.tab_bar.inner_margin = bar.padding_or(self.tab_bar.inner_margin);
	if (bar.has(GAP)) self.tab.spacing = bar.gap;
	if (bar.has(HEIGHT))
	{
		self.tab_bar.height = bar.height;
	}
	else if (tab_sets_height(base) || tab_sets_height(selected) || tab_sets_height(focused))
	{
		// Follow the tab title font: the tallest tab title (text plus padding) plus the bar's padding.
		float h = math::max(tab_title_height(ui, base, default_pad),
			math::max(tab_title_height(ui, selected, default_pad), tab_title_height(ui, focused, default_pad)));
		self.tab_bar.height = h + (float)self.tab_bar.inner_margin.top + (float)self.tab_bar.inner_margin.bottom;
	}

	// The tab body.
	StyleProps* body = ui.style_props(DOCK_TAB_BODY);
	TabBodyStyle* b = &self.tab.tab_body;
	if (body.has(BACKGROUND)) b.bg_fill = body.background.average_color();
	if (body.has(BORDER_TOP_WIDTH)) b.stroke.width = body.border_width[0];
	if (body.has(BORDER_TOP_COLOR)) b.stroke.color = body.border_color[0];
	b.corner_radius = corner_radius_or(body, b.corner_radius);
	b.inner_margin = body.padding_or(b.inner_margin);

	// Separators.
	StyleProps* sep = ui.style_props(DOCK_SEPARATOR);
	if (sep.has(BACKGROUND)) self.separator.color_idle = sep.background.average_color();
	if (sep.has(WIDTH)) self.separator.width = sep.width;
	StyleProps* sep_hover = ui.style_props(DOCK_SEPARATOR, {}, { .hovered = true });
	if (sep_hover.has(BACKGROUND)) self.separator.color_hovered = sep_hover.background.average_color();
	StyleProps* sep_drag = ui.style_props(DOCK_SEPARATOR, {}, { .active = true });
	if (sep_drag.has(BACKGROUND)) self.separator.color_dragged = sep_drag.background.average_color();

	// The drop overlay.
	StyleProps* ov = ui.style_props(DOCK_OVERLAY);
	OverlayStyle* o = &self.overlay;
	if (ov.has(BACKGROUND)) o.selection_color = ov.background.average_color();
	if (ov.has(COLOR)) o.button_color = ov.color;
	if (ov.has(BORDER_TOP_WIDTH)) o.button_border_stroke.width = ov.border_width[0];
	if (ov.has(BORDER_TOP_COLOR)) o.button_border_stroke.color = ov.border_color[0];
	if (ov.has(OUTLINE_WIDTH)) o.selection_stroke_width = ov.outline_width;
	// `dock_overlay:hover`: only what the hover rules set differently from the plain ones.
	StyleProps* ovh = ui.style_props(DOCK_OVERLAY, {}, { .hovered = true });
	LeafHighlighting* hl = &o.hovered_leaf_highlight;
	if (hover_sets(ovh, ov, BACKGROUND)) hl.color = ovh.background.average_color();
	if (hover_sets(ovh, ov, BORDER_TOP_WIDTH)) hl.stroke.width = ovh.border_width[0];
	if (hover_sets(ovh, ov, BORDER_TOP_COLOR)) hl.stroke.color = ovh.border_color[0];
	if (hover_sets(ovh, ov, EXPANSION)) hl.expansion = ovh.expansion;
	for (int i = 0; i < 4; i++)
	{
		if (!hover_sets(ovh, ov, egui::prop_offset(RADIUS_TOP_LEFT, i))) continue;
		char r = (char)math::clamp(math::round(ovh.radius[i]), 0.0f, 255.0f);
		switch (i)
		{
			case 0: hl.corner_radius.nw = r;
			case 1: hl.corner_radius.ne = r;
			case 2: hl.corner_radius.se = r;
			default: hl.corner_radius.sw = r;
		}
	}

	// The buttons, by class.
	ButtonsStyle* bs = &self.buttons;
	apply_button_props(ui, "close", &bs.close_tab_color, &bs.close_tab_active_color, &bs.close_tab_bg_fill, null);
	apply_button_props(ui, "add", &bs.add_tab_color, &bs.add_tab_active_color, &bs.add_tab_bg_fill, &bs.add_tab_border_color);
	apply_button_props(ui, "close_all", &bs.close_all_tabs_color, &bs.close_all_tabs_active_color, &bs.close_all_tabs_bg_fill,
		&bs.close_all_tabs_border_color);
	apply_button_props(ui, "collapse", &bs.collapse_tabs_color, &bs.collapse_tabs_active_color, &bs.collapse_tabs_bg_fill,
		&bs.collapse_tabs_border_color);
	apply_button_props(ui, "minimize", &bs.minimize_window_color, &bs.minimize_window_active_color, &bs.minimize_window_bg_fill,
		&bs.minimize_window_border_color);
	apply_button_props(ui, "show_tab_bar", &bs.show_tab_bar_color, &bs.show_tab_bar_active_color, null, null);
	StyleProps* disabled = ui.style_props(DOCK_BUTTON, (ClassName[]){ "close_all" }, { .disabled = true });
	if (disabled.has(COLOR)) bs.close_all_tabs_disabled_color = disabled.color;
}

<* Lay one tab state's properties over its interaction style. *>
fn void apply_tab_props(TabInteractionStyle* s, StyleProps* p) @private
{
	if (p.has(BACKGROUND)) s.bg_fill = p.background.average_color();
	if (p.has(COLOR)) s.text_color = p.color;
	if (p.has(BORDER_TOP_COLOR)) s.outline_color = p.border_color[0];
	s.corner_radius = corner_radius_or(p, s.corner_radius);
}

<* `base` with the corner radii set in `p` (rounded to whole points, as `CornerRadius` stores them). *>
fn CornerRadius corner_radius_or(StyleProps* p, CornerRadius base) @private
{
	float[<4>] r = math::clamp(p.radius, (float[<4>]){ 0, 0, 0, 0 }, (float[<4>]){ 255, 255, 255, 255 });
	if (p.has(RADIUS_TOP_LEFT)) base.nw = (char)math::round(r[0]);
	if (p.has(RADIUS_TOP_RIGHT)) base.ne = (char)math::round(r[1]);
	if (p.has(RADIUS_BOTTOM_RIGHT)) base.se = (char)math::round(r[2]);
	if (p.has(RADIUS_BOTTOM_LEFT)) base.sw = (char)math::round(r[3]);
	return base;
}

<* Does `hover` set `prop` to something `plain` doesn't (a value only a `:hover` rule gives)? *>
fn bool hover_sets(StyleProps* hover, StyleProps* plain, StyleProp prop) @private
{
	if (!hover.has(prop)) return false;
	if (!plain.has(prop)) return true;
	switch (prop)
	{
		case BACKGROUND: return !hover.background.eq(&plain.background);
		case BORDER_TOP_WIDTH: return hover.border_width[0] != plain.border_width[0];
		case BORDER_TOP_COLOR: return hover.border_color[0] != plain.border_color[0];
		case EXPANSION: return hover.expansion != plain.expansion;
		case RADIUS_TOP_LEFT:
		case RADIUS_TOP_RIGHT:
		case RADIUS_BOTTOM_RIGHT:
		case RADIUS_BOTTOM_LEFT:
			int i = (int)prop.ordinal - (int)StyleProp.RADIUS_TOP_LEFT.ordinal;
			return hover.radius[i] != plain.radius[i];
		default: return true;
	}
}

<* Lay the rules of `dock_button.<class>` over one button's colors (null: the button has no such field). *>
fn void apply_button_props(Ui* ui, String class, Color32* color, Color32* active_color, Color32* bg_fill, Color32* border_color) @private
{
	ClassName[1] classes = { class };
	StyleProps* p = ui.style_props(DOCK_BUTTON, classes[..]);
	if (p.has(COLOR)) *color = p.color;
	if (border_color && p.has(BORDER_LEFT_COLOR)) *border_color = p.border_color[3];
	StyleProps* h = ui.style_props(DOCK_BUTTON, classes[..], { .hovered = true });
	if (h.has(COLOR)) *active_color = h.color;
	if (bg_fill && h.has(BACKGROUND)) *bg_fill = h.background.average_color();
}

<* Does a tab rule change the tab's height (its font size, vertical padding or height)? *>
fn bool tab_sets_height(StyleProps* p) @private
	=> p.has(FONT_SIZE) || p.has(PADDING_TOP) || p.has(PADDING_BOTTOM) || p.has(HEIGHT) || p.has(MIN_HEIGHT);

<*
 The height of a tab title with these properties: its font's row height plus the vertical padding (`default_pad`
 for a side no rule sets), at least `min-height`; `height` if set.
*>
fn float tab_title_height(Ui* ui, StyleProps* p, float default_pad) @private
{
	FontId font = p.font_or(ui.style.text_style_font(BUTTON));
	float h = ui.ctx.fonts().row_height(font);
	h += p.has(PADDING_TOP) ? p.padding[0] : default_pad;
	h += p.has(PADDING_BOTTOM) ? p.padding[2] : default_pad;
	if (p.has(MIN_HEIGHT)) h = math::max(h, p.min_height);
	if (p.has(HEIGHT)) h = p.height;
	return h;
}

<*
 The layout of one tab title under the stylesheet: its font, padding (top right bottom left) and fixed width
 (0: none). Without a stylesheet: the `BUTTON` font and `TAB_TITLE_PADDING` left and right.
*>
struct TabTitleLayout
{
	FontSelection font;
	float[<4>] padding;
	float width;
	float faux_bold;      // horizontal offset of the second pass of an emulated bold `font-weight` (0: none)
	StyleProps* props;    // the cascaded tab properties (null without a stylesheet)
}

<* The layout of a tab title in the states `active` (`:selected`) and `focused` (`:focus`). *>
fn TabTitleLayout tab_title_layout(Ui* ui, bool active, bool focused)
{
	TabTitleLayout l = { .font = font_selection::from_style(BUTTON), .padding = { 0, TAB_TITLE_PADDING, 0, TAB_TITLE_PADDING } };
	StyleProps* p = ui.style_props(DOCK_TAB, {}, { .selected = active, .focused = focused });
	if (!p) return l;
	l.props = p;
	FontId font = ui.style.text_style_font(BUTTON);
	if (p.has_font())
	{
		font = p.font_or(font);
		l.font = font_selection::from_font_id(font);
	}
	for (int i = 0; i < 4; i++)
	{
		if (p.has(egui::prop_offset(PADDING_TOP, i))) l.padding[i] = p.padding[i];
	}
	if (p.has(WIDTH)) l.width = p.width;
	l.faux_bold = p.faux_bold_offset(font.size);
	return l;
}
