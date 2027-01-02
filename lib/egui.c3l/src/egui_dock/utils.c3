<*
 Pixel snapping and style fading helpers (egui_dock/src/utils.rs).

 Rust passes `f32::floor` / `f32::ceil` / `f32::round` as the `map` of `map_to_pixel`; in C3 those are macros,
 so pass `&egui_dock::floor_f32`, `&egui_dock::ceil_f32` or `&egui_dock::round_f32` (or any `PixelMapFn`).
*>
module egui_dock;
import egui, emath, ecolor, epaint, std::math @norecurse;

<* A rounding function applied to a coordinate in physical pixels (Rust: `fn(f32) -> f32`). *>
alias PixelMapFn = fn float(float);

<* `f32::floor` as a function pointer (not in Rust: `math::floor` is a macro in C3). *>
fn float floor_f32(float x) => math::floor(x);
<* `f32::ceil` as a function pointer (not in Rust: `math::ceil` is a macro in C3). *>
fn float ceil_f32(float x) => math::ceil(x);
<* `f32::round` as a function pointer (not in Rust: `math::round` is a macro in C3). *>
fn float round_f32(float x) => math::round(x);

<* Grow `rect` outward to whole physical pixels: `min` is floored and `max` is ceiled. *>
fn Rect expand_to_pixel(Rect rect, float ppi) @inline
{
	rect.min = map_to_pixel_pos(rect.min, ppi, &floor_f32);
	rect.max = map_to_pixel_pos(rect.max, ppi, &ceil_f32);
	return rect;
}

<* Map both coordinates of `pos` to physical pixels with `map`. *>
fn Pos2 map_to_pixel_pos(Pos2 pos, float ppi, PixelMapFn map) @inline
{
	pos.x = map_to_pixel(pos.x, ppi, map);
	pos.y = map_to_pixel(pos.y, ppi, map);
	return pos;
}

<* `map(point * ppi) / ppi`: snap a coordinate in points to the physical pixel grid. *>
fn float map_to_pixel(float point, float ppi, PixelMapFn map) @inline => map(point * ppi) / ppi;

<* Set the size of `rect`, keeping its center. *>
fn void rect_set_size_centered(Rect* rect, Vec2 size)
{
	Pos2 center = rect.center();
	rect.set_width(size.x);
	rect.set_height(size.y);
	rect.set_center(center);
}

<*
 Shrink a rectangle so that the stroke is fully contained inside
 the original rectangle.
*>
fn Rect rect_stroke_box(Rect rect, float width) => rect.expand(-math::ceil(width / 2.0f));

<* Fade a `egui_dock::Style` to a certain opacity (Rust: `pub(super)`). *>
fn void fade_dock_style(egui_dock::Style* style, float factor)
{
	style.main_surface_border_stroke.color = style.main_surface_border_stroke.color.linear_multiply(factor);
	fade_tab_style(&style.tab, factor);
	fade_button_style(&style.buttons, factor);
	fade_seperator_style(&style.separator, factor);
	fade_tab_bar_style(&style.tab_bar, factor);
}

fn void fade_tab_bar_style(TabBarStyle* style, float factor) @private
{
	style.hline_color = style.hline_color.linear_multiply(factor);
	style.bg_fill = style.bg_fill.linear_multiply(factor);
}

fn void fade_seperator_style(egui_dock::SeparatorStyle* style, float factor) @private
{
	style.color_idle = style.color_idle.linear_multiply(factor);
	style.color_hovered = style.color_hovered.linear_multiply(factor);
	style.color_dragged = style.color_dragged.linear_multiply(factor);
}

fn void fade_button_style(ButtonsStyle* style, float factor) @private
{
	style.close_tab_color = style.close_tab_color.linear_multiply(factor);
	style.close_tab_active_color = style.close_tab_active_color.linear_multiply(factor);
	style.close_tab_bg_fill = style.close_tab_bg_fill.linear_multiply(factor);
	style.add_tab_color = style.add_tab_color.linear_multiply(factor);
	style.add_tab_active_color = style.add_tab_active_color.linear_multiply(factor);
	style.add_tab_bg_fill = style.add_tab_bg_fill.linear_multiply(factor);
	style.add_tab_border_color = style.add_tab_border_color.linear_multiply(factor);
}

fn void fade_tab_style(TabStyle* style, float factor) @private
{
	fade_tab_interaction_style(&style.active, factor);
	fade_tab_interaction_style(&style.inactive, factor);
	fade_tab_interaction_style(&style.focused, factor);
	fade_tab_interaction_style(&style.hovered, factor);
	fade_tab_body_style(&style.tab_body, factor);
}

fn void fade_tab_interaction_style(TabInteractionStyle* style, float factor) @private
{
	style.outline_color = style.outline_color.linear_multiply(factor);
	style.bg_fill = style.bg_fill.linear_multiply(factor);
	style.text_color = style.text_color.linear_multiply(factor);
}

fn void fade_tab_body_style(TabBodyStyle* style, float factor) @private
{
	style.stroke.color = style.stroke.color.linear_multiply(factor);
	style.bg_fill = style.bg_fill.linear_multiply(factor);
}

<* Fade a `egui::style::Visuals` to a certain opacity (Rust: `pub(super)`). *>
fn void fade_visuals(Visuals* visuals, float factor)
{
	if (visuals.has_override_text_color)
	{
		visuals.override_text_color = visuals.override_text_color.linear_multiply(factor);
	}
	visuals.hyperlink_color = visuals.hyperlink_color.linear_multiply(factor);
	visuals.faint_bg_color = visuals.faint_bg_color.linear_multiply(factor);
	visuals.extreme_bg_color = visuals.extreme_bg_color.linear_multiply(factor);
	visuals.warn_fg_color = visuals.warn_fg_color.linear_multiply(factor);
	visuals.error_fg_color = visuals.error_fg_color.linear_multiply(factor);
	visuals.window_fill = visuals.window_fill.linear_multiply(factor);
	// Rust computes the panel fill from `window_fill` too.
	visuals.panel_fill = visuals.window_fill.linear_multiply(factor);
	fade_widgets(&visuals.widgets, factor);
}

fn void fade_widgets(Widgets* widgets, float factor) @private
{
	fade_widget_visuals(&widgets.noninteractive, factor);
	fade_widget_visuals(&widgets.inactive, factor);
	fade_widget_visuals(&widgets.hovered, factor);
	fade_widget_visuals(&widgets.active, factor);
	fade_widget_visuals(&widgets.open, factor);
}

fn void fade_widget_visuals(WidgetVisuals* visuals, float factor) @private
{
	visuals.bg_fill = visuals.bg_fill.linear_multiply(factor);
	visuals.weak_bg_fill = visuals.weak_bg_fill.linear_multiply(factor);
	visuals.bg_stroke.color = visuals.bg_stroke.color.linear_multiply(factor);
	visuals.fg_stroke.color = visuals.fg_stroke.color.linear_multiply(factor);
}
