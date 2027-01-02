<*
 Look and feel (egui_dock/src/style.rs).

 Rust's `Option<T>` fields are `has_x` + `x`. Construct with `style::default_()` (Rust: `Style::default()`) or
 `style::from_egui(&egui_style)`; each sub-style has the same pair in its own sub-module
 (`buttons_style::from_egui`, `tab_interaction_style::from_egui_active`, ...).

 `egui_dock::Style` has the same name as `egui::Style`, and the sub-module `egui_dock::style` the same name as
 `egui::style`: write `egui_dock::Style` / `egui_dock::style::from_egui(...)` where both modules are imported.
*>
module egui_dock;
import egui, emath, ecolor, epaint;

<* Left or right alignment for tab add button. *>
enum TabAddAlign
{
	LEFT,
	RIGHT,
}

<*
 Lets you change how tabs and the `DockArea` should look and feel.
 `Style` is divided into several, more specialized structs that handle individual elements of the UI.

 Your `Style` can inherit all its properties from an `egui::Style` through the `style::from_egui` function.

 ```c3
 // Inherit the look and feel from egui.
 egui_dock::Style style = egui_dock::style::from_egui(ui.style());
 // Modify a few fields.
 style.overlay.overlay_type = HIGHLIGHTED_AREAS;
 style.buttons.add_tab_align = LEFT;
 ```
*>
struct Style
{
	<* Sets padding to indent from the edges of the window. By `Default` it's `None` (`has_dock_area_padding`). *>
	bool has_dock_area_padding;
	Margin dock_area_padding;
	Stroke main_surface_border_stroke;
	CornerRadius main_surface_border_rounding;
	ButtonsStyle buttons;
	SeparatorStyle separator;
	TabBarStyle tab_bar;
	TabStyle tab;
	OverlayStyle overlay;
}

<* Specifies the look and feel of buttons. *>
struct ButtonsStyle
{
	<* Color of the close tab button. *>
	Color32 close_tab_color;
	<* Color of the active close tab button. *>
	Color32 close_tab_active_color;
	<* Color of the background close tab button. *>
	Color32 close_tab_bg_fill;
	<* Left or right aligning of the add tab button. *>
	TabAddAlign add_tab_align;
	<* Color of the add tab button. *>
	Color32 add_tab_color;
	<* Color of the active add tab button. *>
	Color32 add_tab_active_color;
	<* Color of the add tab button's background. *>
	Color32 add_tab_bg_fill;
	<* Color of the add tab button's left border. *>
	Color32 add_tab_border_color;
	<* Color of the close all tabs button. *>
	Color32 close_all_tabs_color;
	<* Color of the active close all tabs button. *>
	Color32 close_all_tabs_active_color;
	<* Color of the close all tabs button's background. *>
	Color32 close_all_tabs_bg_fill;
	<* Color of the close all tabs button's left border. *>
	Color32 close_all_tabs_border_color;
	<* Color of disabled close all tabs button. *>
	Color32 close_all_tabs_disabled_color;
	<* Color of the collapse tabs button. *>
	Color32 collapse_tabs_color;
	<* Color of the active collapse tabs button. *>
	Color32 collapse_tabs_active_color;
	<* Color of the collapse tabs button's background. *>
	Color32 collapse_tabs_bg_fill;
	<* Color of the collapse tabs button's left border. *>
	Color32 collapse_tabs_border_color;
	<* Color of the minimize window button. *>
	Color32 minimize_window_color;
	<* Color of the active minimize window button. *>
	Color32 minimize_window_active_color;
	<* Color of the minimize window button's background. *>
	Color32 minimize_window_bg_fill;
	<* Color of the minimize window button's left border. *>
	Color32 minimize_window_border_color;
	<* Color of the show tab bar triangle button. *>
	Color32 show_tab_bar_color;
	<* Color of the show tab bar triangle button when hovered. *>
	Color32 show_tab_bar_active_color;
	<* Size of the show tab bar triangle button. *>
	float show_tab_bar_size;
	<* How much the show tab bar button grows when hovered. *>
	float show_tab_bar_hover_expand;
}

<* Specifies the look and feel of node separators. *>
struct SeparatorStyle
{
	<* Width of the rectangle separator between nodes. By `Default` it's `1.0`. *>
	float width;
	<*
	 Extra width added to the "logical thickness" of the rectangle so it's
	 easier to grab. By `Default` it's `4.0`.
	*>
	float extra_interact_width;
	<*
	 Limit for the allowed area for the separator offset. By `Default` it's `175.0`.
	 `bigger value > less allowed offset` for the current window size.
	*>
	float extra;
	<*
	 Maximum distance between two perpendicular separators that could be dragged as
	 one junction. By `Default` it's `8.0`.
	*>
	float junction_merge_distance;
	<* How far a focused separator moves per arrow key press. By `Default` it's `16.0`. *>
	float arrow_key_step_distance;
	<* Idle color of the rectangle separator. By `Default` it's `color32::BLACK`. *>
	Color32 color_idle;
	<* Hovered color of the rectangle separator. By `Default` it's `color32::GRAY`. *>
	Color32 color_hovered;
	<* Dragged color of the rectangle separator. By `Default` it's `color32::WHITE`. *>
	Color32 color_dragged;
}

<* Specifies the look and feel of tab bars. *>
struct TabBarStyle
{
	<* Background color of tab bar. By `Default` it's `color32::WHITE`. *>
	Color32 bg_fill;
	<* Height of the tab bar. By `Default` it's `24.0`. *>
	float height;
	<* Inner margin of tab bar. By `Default` it's `margin::ZERO`. *>
	Margin inner_margin;
	<* Show a scroll bar when tab bar overflows. By `Default` it's `true`. *>
	bool show_scroll_bar_on_overflow;
	<* Tab corner_radius. By `Default` it's `CornerRadius::default`. *>
	CornerRadius corner_radius;
	<*
	 Color of the line separating the tab name area from the tab content area.
	 By `Default` it's `color32::BLACK`.
	*>
	Color32 hline_color;
	<*
	 Whether tab titles expand to fill the width of their tab bars.
	 By `Default` it's `false`.
	*>
	bool fill_tab_bar;
}

<* Specifies the look and feel of an individual tab. *>
struct TabStyle
{
	<* Style of the tab when it is active. *>
	TabInteractionStyle active;
	<* Style of the tab when it is inactive. *>
	TabInteractionStyle inactive;
	<* Style of the tab when it is focused. *>
	TabInteractionStyle focused;
	<* Style of the tab when it is hovered. *>
	TabInteractionStyle hovered;
	<* Style of the tab when it is inactive and has keyboard focus. *>
	TabInteractionStyle inactive_with_kb_focus;
	<* Style of the tab when it is active and has keyboard focus. *>
	TabInteractionStyle active_with_kb_focus;
	<* Style of the tab when it is focused and has keyboard focus. *>
	TabInteractionStyle focused_with_kb_focus;
	<* Style for the tab body. *>
	TabBodyStyle tab_body;
	<*
	 If `true`, show the hline below the active tabs name.
	 If `false`, show the active tab as merged with the tab ui area.
	 By `Default` it's `false`.
	*>
	bool hline_below_active_tab_name;
	<* Spacing between tabs. *>
	float spacing;
	<*
	 The minimum width of the tab (`has_minimum_width`).

	 The tab title or `TabBarStyle.fill_tab_bar` may make the tab
	 wider than this but never shorter.
	*>
	bool has_minimum_width;
	float minimum_width;
}

<* Specifies the look and feel of individual tabs while they are being interacted with. *>
struct TabInteractionStyle
{
	<* Color of the outline around tabs. By `Default` it's `color32::BLACK`. *>
	Color32 outline_color;
	<* Tab corner radius. By `Default` it's `CornerRadius::default`. *>
	CornerRadius corner_radius;
	<* Colour of the tab's background. By `Default` it's `color32::WHITE`. *>
	Color32 bg_fill;
	<* Color of the title text. *>
	Color32 text_color;
}

<* Specifies the look and feel of the tab body. *>
struct TabBodyStyle
{
	<* Inner margin of tab body. By `Default` it's `margin::same(4)`. *>
	Margin inner_margin;
	<* The stroke of the tabs border. By `Default` it's `Stroke::default`. *>
	Stroke stroke;
	<* Tab corner radius. By `Default` it's `CornerRadius::default`. *>
	CornerRadius corner_radius;
	<* Colour of the tab's background. By `Default` it's `color32::WHITE`. *>
	Color32 bg_fill;
	<*
	 Optional height override for the draggable area when the tab bar is hidden (`has_hidden_tab_bar_drag_height`).

	 When `None` (default), the drag area height equals `TabBodyStyle.inner_margin.top`.
	 When `Some(height)`, the drag area uses this height instead, overlapping the tab body
	 content without shifting it down.
	 Setting this to `Some(0.0)` disables dragging from the hidden tab bar entirely.
	*>
	bool has_hidden_tab_bar_drag_height;
	float hidden_tab_bar_drag_height;
}

<* Specifies the look and feel of the tab drop overlay. *>
struct OverlayStyle
{
	<*
	 Sets selection color for the placing area of the tab where this tab targeted on it.
	 By `Default` it's `(0, 191, 255)` (light blue) with `0.5` capacity.
	*>
	Color32 selection_color;
	<* Width of stroke when a selection uses an outline instead of filled rectangle. *>
	float selection_stroke_width;
	<* Units of padding between each button. *>
	float button_spacing;
	<* Max side length of a button on the overlay. *>
	float max_button_size;
	<*
	 Style of the additional highlighting rectangle drawn on the surface which you're attempting to drop a tab in.

	 By default this value shows no highlighting.
	*>
	LeafHighlighting hovered_leaf_highlight;
	<* Opacity which surfaces will fade to in a range of `0.0..=1.0`. *>
	float surface_fade_opacity;
	<* The color of the overlay buttons. *>
	Color32 button_color;
	<* The stroke of the button border. *>
	Stroke button_border_stroke;
	<* The type of overlay used. *>
	OverlayType overlay_type;
	<* The feel of the overlay, timings, detection, etc. *>
	OverlayFeel feel;
}

<* Specifies the feel of the tab drop overlay, i.e. anything non-visual about the overlay. *>
struct OverlayFeel
{
	<* range is `0.0..=1.0`. *>
	float window_drop_coverage;
	<* range is `0.0..=1.0`. *>
	float center_drop_coverage;
	<*
	 The amount of time windows should stay faded despite not needing to, prevents quick mouse movements from
	 causing flashing.
	*>
	float fade_hold_time;
	<* Amount of time the overlay waits before dropping a preference it may have for a node. *>
	float max_preference_time;
	<* Units which the buttons interact area will be expanded by. *>
	float interact_expansion;
}

<* Specifies the type of overlay used. *>
enum OverlayType
{
	<*
	 Shows highlighted areas predicting where a dropped tab would land were it to be dropped this frame.

	 Always used when hovering over tabs and tab head.
	*>
	HIGHLIGHTED_AREAS,
	<*
	 Shows icons indicating the possible drop positions which the user may hover over to drop a tab at that given
	 location.

	 This is the default type of overlay for leaves.
	*>
	WIDGETS,
}

<* Highlighting on the currently hovered leaf. *>
struct LeafHighlighting
{
	<* Fill color. *>
	Color32 color;
	<* Rounding of the resulting rectangle. *>
	CornerRadius corner_radius;
	<* Stroke. *>
	Stroke stroke;
	<* Amount of egui units which each side should expand. *>
	float expansion;
}

// ----------------------------------------------------------------------------

module egui_dock::style;
import egui_dock, egui, ecolor, epaint;

<* Size of the add tab button (Rust: `pub(crate) Style::TAB_ADD_BUTTON_SIZE`). *>
const float TAB_ADD_BUTTON_SIZE = 24.0;
<* Size of the plus of the add tab button (Rust: `pub(crate) Style::TAB_ADD_PLUS_SIZE`). *>
const float TAB_ADD_PLUS_SIZE = 12.0;
<* Size of the close tab button (Rust: `pub(crate) Style::TAB_CLOSE_BUTTON_SIZE`). *>
const float TAB_CLOSE_BUTTON_SIZE = 24.0;
<* Size of the X of the close tab button (Rust: `pub(crate) Style::TAB_CLOSE_X_SIZE`). *>
const float TAB_CLOSE_X_SIZE = 9.0;
<* Size of the close all button (Rust: `pub(crate) Style::TAB_CLOSE_ALL_BUTTON_SIZE`). *>
const float TAB_CLOSE_ALL_BUTTON_SIZE = 24.0;
<* Size of the icon of the close all button (Rust: `pub(crate) Style::TAB_CLOSE_ALL_SIZE`). *>
const float TAB_CLOSE_ALL_SIZE = 10.0;
<* Size of the collapse button (Rust: `pub(crate) Style::TAB_COLLAPSE_BUTTON_SIZE`). *>
const float TAB_COLLAPSE_BUTTON_SIZE = 24.0;
<* Size of the arrow of the collapse button (Rust: `pub(crate) Style::TAB_COLLAPSE_ARROW_SIZE`). *>
const float TAB_COLLAPSE_ARROW_SIZE = 10.0;
<* Size of the expand button (Rust: `pub(crate) Style::TAB_EXPAND_BUTTON_SIZE`). *>
const float TAB_EXPAND_BUTTON_SIZE = 24.0;
<* Size of the arrow of the expand button (Rust: `pub(crate) Style::TAB_EXPAND_ARROW_SIZE`). *>
const float TAB_EXPAND_ARROW_SIZE = 10.0;

<* Rust: `Default for Style`. *>
fn egui_dock::Style default_() => {
	.main_surface_border_stroke = { 0, color32::BLACK },
	.buttons = buttons_style::default_(),
	.separator = separator_style::default_(),
	.tab_bar = tab_bar_style::default_(),
	.tab = tab_style::default_(),
	.overlay = overlay_style::default_(),
};

<*
 Derives relevant fields from `egui::Style` and sets the remaining fields to their default values.

 Fields overwritten by `egui::Style` are:
 - `Style.main_surface_border_stroke`

 See also: `buttons_style::from_egui`, `separator_style::from_egui`, `tab_bar_style::from_egui`,
 `tab_style::from_egui`
*>
fn egui_dock::Style from_egui(egui::Style* style)
{
	egui_dock::Style s = default_();
	s.main_surface_border_stroke = stroke::NONE;
	s.main_surface_border_rounding = corner_radius::ZERO;
	s.buttons = buttons_style::from_egui(style);
	s.separator = separator_style::from_egui(style);
	s.tab_bar = tab_bar_style::from_egui(style);
	s.tab = tab_style::from_egui(style);
	s.overlay = overlay_style::from_egui(style);
	return s;
}

module egui_dock::buttons_style;
import egui_dock, egui, ecolor, epaint;

<* Rust: `Default for ButtonsStyle`. *>
fn ButtonsStyle default_() => {
	.close_tab_color = color32::WHITE,
	.close_tab_active_color = color32::WHITE,
	.close_tab_bg_fill = color32::GRAY,
	.add_tab_align = RIGHT,
	.add_tab_color = color32::WHITE,
	.add_tab_active_color = color32::WHITE,
	.add_tab_bg_fill = color32::GRAY,
	.add_tab_border_color = color32::BLACK,
	.close_all_tabs_color = color32::WHITE,
	.close_all_tabs_active_color = color32::WHITE,
	.close_all_tabs_bg_fill = color32::GRAY,
	.close_all_tabs_border_color = color32::BLACK,
	.close_all_tabs_disabled_color = color32::LIGHT_GRAY,
	.collapse_tabs_color = color32::WHITE,
	.collapse_tabs_active_color = color32::WHITE,
	.collapse_tabs_bg_fill = color32::GRAY,
	.collapse_tabs_border_color = color32::BLACK,
	.minimize_window_color = color32::WHITE,
	.minimize_window_active_color = color32::WHITE,
	.minimize_window_bg_fill = color32::GRAY,
	.minimize_window_border_color = color32::BLACK,
	.show_tab_bar_color = color32::GRAY,
	.show_tab_bar_active_color = color32::WHITE,
	.show_tab_bar_size = 10.0,
	.show_tab_bar_hover_expand = 1.0,
};

<*
 Derives relevant fields from `egui::Style` and sets the remaining fields to their default values.

 Fields overwritten by `egui::Style` are the colors of the close tab, add tab, close all tabs, collapse tabs,
 minimize window and show tab bar buttons.
*>
fn ButtonsStyle from_egui(egui::Style* style)
{
	Visuals* v = &style.visuals;
	ButtonsStyle s = default_();
	s.close_tab_bg_fill = v.widgets.hovered.bg_fill;
	s.close_tab_color = v.text_color();
	s.close_tab_active_color = v.strong_text_color();
	s.add_tab_bg_fill = v.widgets.hovered.bg_fill;
	s.add_tab_color = v.text_color();
	s.add_tab_active_color = v.strong_text_color();
	s.add_tab_border_color = v.widgets.noninteractive.bg_fill;
	s.close_all_tabs_bg_fill = v.widgets.hovered.bg_fill;
	s.close_all_tabs_color = v.text_color();
	s.close_all_tabs_active_color = v.strong_text_color();
	s.close_all_tabs_border_color = v.widgets.noninteractive.bg_fill;
	s.close_all_tabs_disabled_color = v.widgets.inactive.bg_fill;
	s.collapse_tabs_bg_fill = v.widgets.hovered.bg_fill;
	s.collapse_tabs_color = v.text_color();
	s.collapse_tabs_active_color = v.strong_text_color();
	s.collapse_tabs_border_color = v.widgets.noninteractive.bg_fill;
	s.minimize_window_bg_fill = v.widgets.hovered.bg_fill;
	s.minimize_window_color = v.text_color();
	s.minimize_window_active_color = v.strong_text_color();
	s.minimize_window_border_color = v.widgets.noninteractive.bg_fill;
	s.show_tab_bar_color = v.text_color();
	s.show_tab_bar_active_color = v.strong_text_color();
	return s;
}

module egui_dock::separator_style;
import egui_dock, egui, ecolor, epaint;

<* Rust: `Default for SeparatorStyle`. *>
fn egui_dock::SeparatorStyle default_() => {
	.width = 1.0,
	.extra_interact_width = 2.0,
	.extra = 175.0,
	.junction_merge_distance = 8.0,
	.arrow_key_step_distance = 16.0,
	.color_idle = color32::BLACK,
	.color_hovered = color32::GRAY,
	.color_dragged = color32::WHITE,
};

<*
 Derives relevant fields from `egui::Style` and sets the remaining fields to their default values.

 Fields overwritten by `egui::Style` are:
 - `SeparatorStyle.color_idle`
 - `SeparatorStyle.color_hovered`
 - `SeparatorStyle.color_dragged`
*>
fn egui_dock::SeparatorStyle from_egui(egui::Style* style)
{
	egui_dock::SeparatorStyle s = default_();
	// Same as egui panel resize colors:
	s.color_idle = style.visuals.widgets.noninteractive.bg_stroke.color; // dim
	s.color_hovered = style.visuals.widgets.hovered.fg_stroke.color;     // bright
	s.color_dragged = style.visuals.widgets.active.fg_stroke.color;      // bright
	return s;
}

module egui_dock::tab_bar_style;
import egui_dock, egui, ecolor, epaint;

<* Rust: `Default for TabBarStyle`. *>
fn TabBarStyle default_() => {
	.bg_fill = color32::WHITE,
	.height = 24.0,
	.inner_margin = margin::ZERO,
	.show_scroll_bar_on_overflow = true,
	.hline_color = color32::BLACK,
	.fill_tab_bar = false,
};

<*
 Derives relevant fields from `egui::Style` and sets the remaining fields to their default values.

 Fields overwritten by `egui::Style` are:
 - `TabBarStyle.bg_fill`
 - `TabBarStyle.hline_color`
*>
fn TabBarStyle from_egui(egui::Style* style)
{
	TabBarStyle s = default_();
	s.bg_fill = style.visuals.extreme_bg_color;
	CornerRadius r = style.visuals.widgets.inactive.corner_radius;
	s.corner_radius = { .nw = r.nw + 2, .ne = r.ne + 2, .sw = 0, .se = 0 };
	s.hline_color = style.visuals.widgets.noninteractive.bg_stroke.color;
	return s;
}

module egui_dock::tab_style;
import egui_dock, egui, ecolor, epaint;

<* Rust: `Default for TabStyle`. *>
fn TabStyle default_()
{
	TabInteractionStyle base = tab_interaction_style::default_();
	TabInteractionStyle dark = base;
	dark.text_color = color32::DARK_GRAY;
	TabInteractionStyle black = base;
	black.text_color = color32::BLACK;
	return {
		.active = base,
		.inactive = dark,
		.focused = black,
		.hovered = black,
		.active_with_kb_focus = base,
		.inactive_with_kb_focus = dark,
		.focused_with_kb_focus = black,
		.spacing = 0.0,
		.tab_body = tab_body_style::default_(),
		.hline_below_active_tab_name = false,
	};
}

<* Derives tab styles from `egui::Style`. See also the `tab_interaction_style::from_egui_*` functions and `tab_body_style::from_egui`. *>
fn TabStyle from_egui(egui::Style* style)
{
	TabStyle s = default_();
	s.active = tab_interaction_style::from_egui_active(style);
	s.inactive = tab_interaction_style::from_egui_inactive(style);
	s.focused = tab_interaction_style::from_egui_focused(style);
	s.hovered = tab_interaction_style::from_egui_hovered(style);
	s.active_with_kb_focus = tab_interaction_style::from_egui_active_with_kb_focus(style);
	s.inactive_with_kb_focus = tab_interaction_style::from_egui_inactive_with_kb_focus(style);
	s.focused_with_kb_focus = tab_interaction_style::from_egui_focused_with_kb_focus(style);
	s.tab_body = tab_body_style::from_egui(style);
	return s;
}

module egui_dock::tab_interaction_style;
import egui_dock, egui, ecolor, epaint;

<* Rust: `Default for TabInteractionStyle`. *>
fn TabInteractionStyle default_() => {
	.bg_fill = color32::WHITE,
	.outline_color = color32::BLACK,
	.text_color = color32::DARK_GRAY,
};

<*
 Derives relevant fields from `egui::Style` for an active tab and sets the remaining fields to their default values.

 Fields overwritten by `egui::Style` are `outline_color`, `bg_fill` and `text_color`.
*>
fn TabInteractionStyle from_egui_active(egui::Style* style)
{
	CornerRadius r = style.visuals.widgets.active.corner_radius;
	r.sw = 0;
	r.se = 0;
	return {
		.outline_color = style.visuals.widgets.noninteractive.bg_stroke.color,
		.bg_fill = style.visuals.window_fill,
		.text_color = style.visuals.text_color(),
		.corner_radius = r,
	};
}

<*
 Derives relevant fields from `egui::Style` for an inactive tab and sets the remaining fields to their default values.

 Fields overwritten by `egui::Style` are `outline_color`, `bg_fill` and `text_color`.
*>
fn TabInteractionStyle from_egui_inactive(egui::Style* style)
{
	TabInteractionStyle s = from_egui_active(style);
	s.text_color = style.visuals.text_color();
	s.bg_fill = ecolor::tint_color_towards(style.visuals.window_fill, style.visuals.extreme_bg_color);
	s.outline_color = ecolor::tint_color_towards(style.visuals.widgets.noninteractive.bg_stroke.color, style.visuals.extreme_bg_color);
	return s;
}

<*
 Derives relevant fields from `egui::Style` for a focused tab and sets the remaining fields to their default values.

 Fields overwritten by `egui::Style` are `outline_color`, `bg_fill` and `text_color`.
*>
fn TabInteractionStyle from_egui_focused(egui::Style* style)
{
	TabInteractionStyle s = from_egui_active(style);
	s.text_color = style.visuals.strong_text_color();
	return s;
}

<*
 Derives relevant fields from `egui::Style` for a hovered tab and sets the remaining fields to their default values.

 Fields overwritten by `egui::Style` are `outline_color`, `bg_fill` and `text_color`.
*>
fn TabInteractionStyle from_egui_hovered(egui::Style* style)
{
	TabInteractionStyle s = from_egui_inactive(style);
	s.text_color = style.visuals.strong_text_color();
	s.outline_color = style.visuals.widgets.hovered.bg_stroke.color;
	return s;
}

<*
 Derives relevant fields from `egui::Style` for an active tab with keyboard focus and sets the remaining fields to
 their default values.

 Fields overwritten by `egui::Style` are `outline_color`, `bg_fill` and `text_color`.
*>
fn TabInteractionStyle from_egui_active_with_kb_focus(egui::Style* style)
{
	TabInteractionStyle s = from_egui_active(style);
	s.text_color = style.visuals.strong_text_color();
	s.outline_color = style.visuals.widgets.hovered.bg_stroke.color;
	return s;
}

<*
 Derives relevant fields from `egui::Style` for an inactive tab with keyboard focus and sets the remaining fields to
 their default values.

 Fields overwritten by `egui::Style` are `outline_color`, `bg_fill` and `text_color`.
*>
fn TabInteractionStyle from_egui_inactive_with_kb_focus(egui::Style* style)
{
	TabInteractionStyle s = from_egui_inactive(style);
	s.text_color = style.visuals.strong_text_color();
	s.outline_color = style.visuals.widgets.hovered.bg_stroke.color;
	return s;
}

<*
 Derives relevant fields from `egui::Style` for a focused tab with keyboard focus and sets the remaining fields to
 their default values.

 Fields overwritten by `egui::Style` are `outline_color`, `bg_fill` and `text_color`.
*>
fn TabInteractionStyle from_egui_focused_with_kb_focus(egui::Style* style)
{
	TabInteractionStyle s = from_egui_focused(style);
	s.text_color = style.visuals.strong_text_color();
	s.outline_color = style.visuals.widgets.hovered.bg_stroke.color;
	return s;
}

module egui_dock::tab_body_style;
import egui_dock, egui, ecolor, epaint;

<* Rust: `Default for TabBodyStyle`. *>
fn TabBodyStyle default_() => {
	.inner_margin = margin::same(4),
	.bg_fill = color32::WHITE,
};

<*
 Derives relevant fields from `egui::Style` and sets the remaining fields to their default values.

 Fields overwritten by `egui::Style` are:
 - `TabBodyStyle.inner_margin`
 - `TabBodyStyle.stroke`
 - `TabBodyStyle.bg_fill`
*>
fn TabBodyStyle from_egui(egui::Style* style) => {
	.inner_margin = style.spacing.window_margin,
	.stroke = style.visuals.widgets.noninteractive.bg_stroke,
	.corner_radius = style.visuals.widgets.active.corner_radius,
	.bg_fill = style.visuals.window_fill,
};

module egui_dock::overlay_style;
import egui_dock, egui, ecolor, epaint;

<* Rust: `Default for OverlayStyle`. *>
fn OverlayStyle default_() => {
	.selection_color = color32::from_rgb(0, 191, 255).linear_multiply(0.5),
	.selection_stroke_width = 1.0,
	.button_spacing = 10.0,
	.max_button_size = 100.0,
	.surface_fade_opacity = 0.1,
	.hovered_leaf_highlight = leaf_highlighting::default_(),
	.button_color = color32::from_gray(140),
	.button_border_stroke = { 1.0, color32::from_gray(60) },
	.overlay_type = WIDGETS,
	.feel = overlay_feel::default_(),
};

<*
 Derives relevant fields from `egui::Style` and sets the remaining fields to their default values.

 Fields overwritten by `egui::Style` are:
 - `OverlayStyle.selection_color`
 - `OverlayStyle.button_spacing`
 - `OverlayStyle.button_color`
 - `OverlayStyle.button_border_stroke`
*>
fn OverlayStyle from_egui(egui::Style* style)
{
	OverlayStyle s = default_();
	s.selection_color = style.visuals.selection.bg_fill.linear_multiply(0.5);
	s.button_spacing = style.spacing.icon_spacing;
	s.button_color = style.visuals.widgets.noninteractive.fg_stroke.color;
	s.button_border_stroke = style.visuals.widgets.noninteractive.bg_stroke;
	return s;
}

module egui_dock::overlay_feel;
import egui_dock;

<* Rust: `Default for OverlayFeel`. *>
fn OverlayFeel default_() => {
	.max_preference_time = 0.3,
	.window_drop_coverage = 0.5,
	.center_drop_coverage = 0.25,
	.fade_hold_time = 0.2,
	.interact_expansion = 20.0,
};

module egui_dock::leaf_highlighting;
import egui_dock, ecolor, epaint;

<* Rust: `Default for LeafHighlighting`: transparent, no rounding, no stroke. *>
fn LeafHighlighting default_() => {
	.color = color32::TRANSPARENT,
	.corner_radius = corner_radius::same(0),
	.stroke = stroke::NONE,
	.expansion = 0.0,
};
