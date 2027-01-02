<*
 Style: spacing, colors and fonts of the GUI (egui/src/style/*.rs).
 The `*_ui` editors of the style types are in `style_ui.c3`.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse, std::io;

// ---------------------------------------------------------------------------
// TextStyle, FontSelection (style/text_style.rs)

<*
 Named text styles, mapped to font ids by `Style.text_styles`. Rust: `egui::TextStyle`.
 Rust's `TextStyle::Name(Arc<str>)` (user-named styles in a `BTreeMap`) is not supported: `Style.text_styles` is
 a fixed array indexed by these five variants.
*>
enum TextStyle : char
{
	<* Used when small text is needed. *>
	SMALL,
	<* Normal labels. Easily readable, doesn't take up too much space. *>
	BODY,
	<* Same size as `BODY`, but used when monospace is important (for code snippets, aligning numbers, etc). *>
	MONOSPACE,
	<* Buttons. Maybe slightly bigger than `BODY`. Signifies that the item can be interacted with. *>
	BUTTON,
	<* Heading. Probably larger than `BODY`. *>
	HEADING,
}

<* The font of this text style in `style`. Rust: `TextStyle::resolve`. *>
fn FontId TextStyle.resolve(self, Style* style) => style.text_styles[self.ordinal];

<* The display name: "Small", "Body", ... Rust: `impl Display for TextStyle`. *>
fn String TextStyle.name(self)
{
	switch (self)
	{
		case SMALL: return "Small";
		case BODY: return "Body";
		case MONOSPACE: return "Monospace";
		case BUTTON: return "Button";
		case HEADING: return "Heading";
	}
}

<* Rust: `impl Display for TextStyle`. *>
fn sz? TextStyle.to_format(&self, Formatter* f) @dynamic => f.print(self.name());

<* The default text styles of the default egui theme: the default font of each text style, indexed by `TextStyle` ordinal. Rust: `egui::style::default_text_styles`. *>
fn FontId[TextStyle::len] default_text_styles()
{
	return {
		font_id::proportional(9.0f),    // SMALL
		font_id::proportional(12.5f),   // BODY
		font_id::monospace(12.0f),      // MONOSPACE
		font_id::proportional(12.5f),   // BUTTON
		font_id::proportional(18.0f),   // HEADING
	};
}

<* The variant of a `FontSelection`. *>
enum FontSelectionKind : char
{
	DEFAULT,  // the style's override font / text style, else the fallback (Rust: `FontSelection::Default`)
	FONT_ID,  // a specific font (Rust: `FontSelection::FontId`)
	STYLE,    // a text style (Rust: `FontSelection::Style`)
}

<*
 A way to select a `FontId`, either by picking one directly or by using a `TextStyle`.
 The zero value is `FontSelection::Default`. Rust: `egui::FontSelection`.
*>
struct FontSelection
{
	FontSelectionKind kind;
	FontId font_id;   // for FONT_ID
	TextStyle style;  // for STYLE
}

<*
 Resolve to a `FontId`. On `DEFAULT` and no override in the style, this resolves to `TextStyle.BODY`.
 Rust: `FontSelection::resolve`.
*>
fn FontId FontSelection.resolve(self, Style* style) => self.resolve_with_fallback(style, font_selection::from_style(BODY));

<*
 Resolve with a final fallback: `fallback` is resolved on `DEFAULT` and no override in the style.
 Rust: `FontSelection::resolve_with_fallback`.
*>
fn FontId FontSelection.resolve_with_fallback(self, Style* style, FontSelection fallback)
{
	switch (self.kind)
	{
		case DEFAULT:
			if (style.has_override_font_id) return style.override_font_id;
			if (style.has_override_text_style) return style.override_text_style.resolve(style);
			if (fallback.kind == DEFAULT) return TextStyle.BODY.resolve(style);
			return fallback.resolve(style);
		case FONT_ID: return self.font_id;
		case STYLE: return self.style.resolve(style);
	}
}

<* Constructors of `FontSelection` (Rust: `FontSelection::...` and its `From` impls). *>
module egui::font_selection;
import egui, emath, ecolor, epaint;

<* Rust: `FontSelection::Default` (also `FontSelection::default()`). *>
fn FontSelection default_() => {};
<* Rust: `FontSelection::FontId(font_id)` / `From<FontId>`. *>
fn FontSelection from_font_id(FontId font_id) => { .kind = FONT_ID, .font_id = font_id };
<* Rust: `FontSelection::Style(text_style)` / `From<TextStyle>`. *>
fn FontSelection from_style(TextStyle style) => { .kind = STYLE, .style = style };

module egui;
import emath, ecolor, epaint, std::math @norecurse, std::io;

// ---------------------------------------------------------------------------
// NumberFormatter (style/number_formatter.rs)

<* Formats a number with between `min_decimals` and `max_decimals` decimals, allocated with `allocator`. *>
alias NumberFormatterFn = fn String(Allocator allocator, double value, usz min_decimals, usz max_decimals, void* user);

<* How numbers are displayed, e.g. in a `DragValue`. Rust: `egui::style::NumberFormatter`. *>
struct NumberFormatter
{
	NumberFormatterFn formatter;  // null: `emath::format_with_decimals_in_range`
	void* user;                   // passed to `formatter`
}

<*
 Format the given number with the given number of decimals.

 Decimals are counted after the decimal point. The minimum number of decimals is usually automatically
 calculated from the sensitivity of the `DragValue` and will usually be respected (e.g. include trailing
 zeroes), but if the given value requires more decimals to represent accurately, more decimals will be shown,
 up to the given max. Rust: `NumberFormatter::format`.
*>
fn String NumberFormatter.format(&self, double value, usz min_decimals, usz max_decimals, Allocator allocator = tmem)
{
	if (!self.formatter) return emath::format_with_decimals_in_range(allocator, value, (sz)min_decimals, (sz)max_decimals);
	return self.formatter(allocator, value, min_decimals, max_decimals, self.user);
}

<* Same formatter function and user pointer. Rust: `impl PartialEq for NumberFormatter` (`Arc::ptr_eq`). *>
fn bool NumberFormatter.eq(&self, NumberFormatter* other) => self.formatter == other.formatter && self.user == other.user;

<* Constructors of `NumberFormatter`. *>
module egui::number_formatter;
import egui, emath, ecolor, epaint;

<* A formatter calling `formatter(allocator, value, min, max, user)`. Rust: `NumberFormatter::new`. *>
fn NumberFormatter new(NumberFormatterFn formatter, void* user = null) => { formatter, user };
<* The default formatter, `emath::format_with_decimals_in_range`. *>
fn NumberFormatter default_() => {};

module egui;
import emath, ecolor, epaint, std::math @norecurse, std::io;

// ---------------------------------------------------------------------------
// StyleModifier (style/mod.rs)

<* A function that changes a style. *>
alias StyleModifierFn = fn void(Style* style, void* user);

<* Something that changes a style, e.g. of a popup. The zero value does nothing. Rust: `egui::style::StyleModifier`. *>
struct StyleModifier
{
	StyleModifierFn f;  // null: no change
	void* user;         // passed to `f`
}

<* Apply the modification to the given `Style`. Usually used with `Ui.style_mut`. Rust: `StyleModifier::apply`. *>
fn void StyleModifier.apply(&self, Style* style)
{
	if (self.f) self.f(style, self.user);
}

<* Constructors of `StyleModifier`. *>
module egui::style_modifier;
import egui, emath, ecolor, epaint;

<* A modifier calling `f(style, user)`. Rust: `StyleModifier::new` / `From<Fn(&mut Style)>`. *>
fn StyleModifier new(StyleModifierFn f, void* user = null) => { f, user };
<* A modifier that replaces the style with `*style` (borrowed: keep it alive). Rust: `From<Style> for StyleModifier`. *>
fn StyleModifier from_style(Style* style) => { fn void(Style* s, void* user) { *s = *(Style*)user; }, style };

module egui;
import emath, ecolor, epaint, std::math @norecurse, std::io;

// ---------------------------------------------------------------------------
// Scroll styles (style/scroll.rs)

<*
 Controls if and how to fade out the sides of a `ScrollArea` to indicate there is more there if you scroll.
 Rust: `egui::style::ScrollFadeStyle`.
*>
struct ScrollFadeStyle
{
	<* Opacity of the fade effect at the outer edge, in 0.0-1.0. Set to 0.0 to disable the fade effect. *>
	float strength;
	<* Size of the fade-area (height for vertical scrolling, width for horizontal scrolling). *>
	float size;
}

<*
 The physics of drag-scrolling a `ScrollArea`, usually on a touch screen.

 Controls how the content keeps coasting after the user lets go (kinetic scrolling), and how it rubber-bands
 when dragged past the edge.

 The velocity decays exponentially, like it does in `UIScrollView` on iOS/macOS:
 v(t) = v0 * exp(-t / decay_time), which means the total coast distance is `v0 * decay_time`, i.e.
 proportional to the release velocity.

 All distances are in ui points, and all velocities in ui points per second.
 Rust: `egui::style::KineticScrollStyle`.
*>
struct KineticScrollStyle
{
	<*
	 Time constant of the exponential velocity decay, in seconds.

	 The velocity is reduced by a factor `e` every `decay_time` seconds, and the total coast distance (in ui
	 points) is `release_velocity * decay_time`, where `release_velocity` is in ui points per second.

	 `UIScrollView.DecelerationRate.normal` (0.998 per millisecond) corresponds to about 0.5 s,
	 and `.fast` (0.99 per millisecond) corresponds to about 0.1 s.

	 Set to `0.0` to disable kinetic scrolling.
	*>
	float decay_time;
	<*
	 Stop the kinetic scrolling when the remaining coast distance is shorter than this many ui points.
	 The exponential decay never reaches zero velocity on its own, so we need a cutoff.
	*>
	float stop_distance;
	<*
	 Let the user drag (or coast) past the edge of the content, with increasing resistance, and spring back
	 when released. Like iOS and macOS. Affects drag-to-scroll (touch) and trackpad scrolling, not mouse
	 wheels or scroll bars.
	*>
	bool rubber_band;
}

<* Constructors of `ScrollFadeStyle` and `KineticScrollStyle`. *>
module egui::scroll_fade_style;
import egui, emath, ecolor, epaint;
<* Rust: `ScrollFadeStyle::default`. *>
fn ScrollFadeStyle default_() => { 0.5f, 20.0f };

module egui::kinetic_scroll_style;
import egui, emath, ecolor, epaint, std::math @norecurse;
<* Rust: `KineticScrollStyle::default`. *>
fn KineticScrollStyle default_() => { 0.5f, 0.5f, true };
<*
 Convert from a per-millisecond deceleration rate (as used by `UIScrollView.DecelerationRate`) to a
 `decay_time` in seconds. `0.998` (iOS normal) is about 0.5 s, `0.99` (iOS fast) about 0.1 s.
 Rust: `KineticScrollStyle::decay_time_from_deceleration_rate_per_ms`.
*>
fn float decay_time_from_deceleration_rate_per_ms(float rate) => -1.0f / (1000.0f * math::ln(rate));

module egui;
import emath, ecolor, epaint, std::math @norecurse, std::io;

<*
 Controls the spacing and visuals of a `ScrollArea`.

 There are three presets to choose from: `scroll_style::solid`, `scroll_style::thin` and
 `scroll_style::floating` (the default).
 Rust: `egui::style::ScrollStyle`.
*>
struct ScrollStyle
{
	<*
	 If `true`, scroll bars float above the content, partially covering it.
	 If `false`, the scroll bars allocate space, shrinking the area available to the contents.

	 This also changes the colors of the scroll-handle to make it more prominent.
	*>
	bool floating;
	<*
	 Extra margin added around the contents of a `ScrollArea`.
	 The scroll bars will be either on top of this margin, or outside of it, depending on the value of `floating`.
	*>
	Margin content_margin;
	<* The width of the scroll bars at it largest. *>
	float bar_width;
	<* Make sure the scroll handle is at least this big. *>
	float handle_min_length;
	<* Margin between contents and scroll bar. *>
	float bar_inner_margin;
	<*
	 Margin between scroll bar and the outer container (e.g. right of a vertical scroll bar).
	 Only makes sense for non-floating scroll bars.
	*>
	float bar_outer_margin;
	<*
	 The thin width of floating scroll bars that the user is NOT hovering.
	 When the user hovers the scroll bars they expand to `bar_width`.
	*>
	float floating_width;
	<*
	 How much space is allocated for a floating scroll bar?

	 Normally this is zero, but you could set this to something small like 4.0 and set
	 `dormant_handle_opacity` and `dormant_background_opacity` to e.g. 0.5 so as to always show a thin scroll bar.
	*>
	float floating_allocated_width;
	<* If true, use colors with more contrast. Good for floating scroll bars. *>
	bool foreground_color;
	<*
	 The opaqueness of the background when the user is neither scrolling nor hovering the scroll area.
	 This is only for floating scroll bars. Solid scroll bars are always opaque.
	*>
	float dormant_background_opacity;
	<*
	 The opaqueness of the background when the user is hovering the scroll area, but not the scroll bar.
	 This is only for floating scroll bars. Solid scroll bars are always opaque.
	*>
	float active_background_opacity;
	<*
	 The opaqueness of the background when the user is hovering over the scroll bars.
	 This is only for floating scroll bars. Solid scroll bars are always opaque.
	*>
	float interact_background_opacity;
	<*
	 The opaqueness of the handle when the user is neither scrolling nor hovering the scroll area.
	 This is only for floating scroll bars. Solid scroll bars are always opaque.
	*>
	float dormant_handle_opacity;
	<*
	 The opaqueness of the handle when the user is hovering the scroll area, but not the scroll bar.
	 This is only for floating scroll bars. Solid scroll bars are always opaque.
	*>
	float active_handle_opacity;
	<*
	 The opaqueness of the handle when the user is hovering over the scroll bars.
	 This is only for floating scroll bars. Solid scroll bars are always opaque.
	*>
	float interact_handle_opacity;
	<* Controls if and how to fade out the sides of the scroll area. *>
	ScrollFadeStyle fade;
	<* How the scroll area keeps moving after the user lets go of a drag. *>
	KineticScrollStyle kinetic;
}

<*
 Width of a solid vertical scrollbar, or height of a horizontal scroll bar, when it is at its widest.
 For floating bars, the allocated width. Rust: `ScrollStyle::allocated_width`.
*>
fn float ScrollStyle.allocated_width(&self)
	=> self.floating ? self.floating_allocated_width : self.bar_inner_margin + self.bar_width + self.bar_outer_margin;

<* egui's default: thin bars on top of the contents that are hidden until the pointer is over the area. *>
const ScrollStyle SCROLL_FLOATING = {
	.floating = true, .bar_width = 10, .handle_min_length = 12, .bar_inner_margin = 4, .bar_outer_margin = 0,
	.floating_width = 2, .floating_allocated_width = 0, .foreground_color = true,
	.dormant_background_opacity = 0.0f, .active_background_opacity = 0.4f, .interact_background_opacity = 0.7f,
	.dormant_handle_opacity = 0.0f, .active_handle_opacity = 0.6f, .interact_handle_opacity = 1.0f,
	.fade = { 0.5f, 20.0f }, .kinetic = { 0.5f, 0.5f, true },
};
<* Classic bars that take up space and are always visible. *>
const ScrollStyle SCROLL_SOLID = {
	.floating = false, .bar_width = 6, .handle_min_length = 12, .bar_inner_margin = 4, .bar_outer_margin = 0,
	.floating_width = 2, .floating_allocated_width = 0, .foreground_color = false,
	.dormant_background_opacity = 0.0f, .active_background_opacity = 0.4f, .interact_background_opacity = 0.7f,
	.dormant_handle_opacity = 0.0f, .active_handle_opacity = 0.6f, .interact_handle_opacity = 1.0f,
	.fade = { 0.5f, 20.0f }, .kinetic = { 0.5f, 0.5f, true },
};

<* Constructors of `ScrollStyle` (Rust: `ScrollStyle::...`). *>
module egui::scroll_style;
import egui, emath, ecolor, epaint;

<* Solid scroll bars that always use up space. Rust: `ScrollStyle::solid`. *>
fn ScrollStyle solid() => egui::SCROLL_SOLID;
<* Thin scroll bars that are always visible and expand on hover. Rust: `ScrollStyle::thin`. *>
fn ScrollStyle thin()
{
	ScrollStyle s = solid();
	s.floating = true;
	s.bar_width = 10;
	s.floating_allocated_width = 6;
	s.foreground_color = false;
	s.dormant_background_opacity = 1;
	s.dormant_handle_opacity = 1;
	s.active_background_opacity = 1;
	s.active_handle_opacity = 1;
	s.interact_background_opacity = 0.6f;
	s.interact_handle_opacity = 0.6f;
	return s;
}
<*
 No scroll bars until you hover the scroll area, at which time they appear faintly, and then expand when you
 hover the scroll bars (the default). Rust: `ScrollStyle::floating`.
*>
fn ScrollStyle floating() => egui::SCROLL_FLOATING;
<* Rust: `ScrollStyle::default` (= `floating`). *>
fn ScrollStyle default_() => egui::SCROLL_FLOATING;

module egui;
import emath, ecolor, epaint, std::math @norecurse, std::io;

<*
 Scroll animation configuration, used when programmatically scrolling somewhere (e.g. with
 `Ui.scroll_to_cursor`).

 The animation duration is calculated based on the distance to be scrolled via `points_per_second` and can be
 clamped to a min / max duration via `duration`.
 Rust: `egui::style::ScrollAnimation`.
*>
struct ScrollAnimation
{
	<* With what speed should we scroll? (Default: 1000.0; `float::inf` = only the duration matters) *>
	float points_per_second;
	<* The min / max scroll duration, in seconds. *>
	Rangef duration;
}

<* Constructors of `ScrollAnimation` (Rust: `ScrollAnimation::...`). *>
module egui::scroll_animation;
import egui, emath, ecolor, epaint;

<* New scroll animation. Rust: `ScrollAnimation::new`. *>
fn ScrollAnimation new(float points_per_second, Rangef duration) => { points_per_second, duration };
<* No animation, scroll instantly. Rust: `ScrollAnimation::none`. *>
fn ScrollAnimation none() => { float::inf, { 0, 0 } };
<* Scroll with a fixed duration of `t` seconds, regardless of distance. Rust: `ScrollAnimation::duration`. *>
fn ScrollAnimation duration(float t) => { float::inf, { t, t } };
<* 1000 points per second, 0.1..0.3 s. Rust: `ScrollAnimation::default`. *>
fn ScrollAnimation default_() => { 1000.0f, { 0.1f, 0.3f } };

module egui;
import emath, ecolor, epaint, std::math @norecurse, std::io;

// ---------------------------------------------------------------------------
// Spacing (style/spacing.rs)

<* Controls the sizes and distances between widgets. Rust: `egui::style::Spacing`. *>
struct Spacing
{
	<*
	 Horizontal and vertical spacing between widgets. To add extra space between widgets, use `Ui.add_space`.

	 `item_spacing` is inserted _after_ adding a widget, so to increase the spacing between widgets `A` and `B`
	 you need to change `item_spacing` before adding `A`.
	*>
	Vec2 item_spacing;
	<* Horizontal and vertical margins within a window frame. *>
	Margin window_margin;
	<* Button size is text size plus this on each side. *>
	Vec2 button_padding;
	<* Horizontal and vertical margins within a menu frame. *>
	Margin menu_margin;
	<* Indent collapsing regions etc by this much. *>
	float indent;
	<*
	 Minimum size of a `DragValue`, color picker button, and other small widgets.
	 `interact_size.y` is the default height of button, slider, etc.
	 Anything clickable should be (at least) this size.
	*>
	Vec2 interact_size;
	<* Default width of a `Slider`. *>
	float slider_width;
	<* Default rail height of a `Slider`. *>
	float slider_rail_height;
	<* Default (minimum) width of a `ComboBox`. *>
	float combo_width;
	<* Default width of a `TextEdit`. *>
	float text_edit_width;
	<* Additional vertical spacing between lines of text. *>
	float extra_text_line_spacing;
	<*
	 Checkboxes, radio button and collapsing headers have an icon at the start.
	 This is the width/height of the outer part of this icon (e.g. the BOX of the checkbox).
	*>
	float icon_width;
	<*
	 Checkboxes, radio button and collapsing headers have an icon at the start.
	 This is the width/height of the inner part of this icon (e.g. the check of the checkbox).
	*>
	float icon_width_inner;
	<*
	 Checkboxes, radio button and collapsing headers have an icon at the start.
	 This is the spacing between the icon and the text.
	*>
	float icon_spacing;
	<* Width of a tooltip (`on_hover_ui`, `on_hover_text` etc). *>
	float tooltip_width;
	<* The default wrapping width of a menu. Items longer than this will wrap to a new line. *>
	float menu_width;
	<* Horizontal distance between a menu and a submenu. *>
	float menu_spacing;
	<* End indented regions with a horizontal line. *>
	bool indent_ends_with_horizontal_line;
	<* Height of a combo-box before showing scroll bars. *>
	float combo_height;
	<* Controls the spacing of a `ScrollArea`. *>
	ScrollStyle scroll;
	<*
	 The size used for the `Ui.max_rect` the first frame.

	 Text will wrap at this width, and images that expand to fill the available space will expand to this size.

	 If the contents are smaller than this size, the area will shrink to fit the contents.
	 If the contents overflow, the area will grow.
	*>
	Vec2 default_area_size;
}

<*
 The small (check mark) and big (frame) icon rectangles of checkboxes and radio buttons, in that order. Rust: `Spacing::icon_rectangles`.
*>
fn Rect[2] Spacing.icon_rectangles(&self, Rect rect)
{
	Rect big = rect::from_center_size({ rect.min.x + self.icon_width * 0.5f, rect.center().y }, { self.icon_width, self.icon_width });
	Rect small = rect::from_center_size(big.center(), { self.icon_width_inner, self.icon_width_inner });
	return { small, big };
}

// ---------------------------------------------------------------------------
// Interaction, DelayedHighlight, FadeOut (style/interaction.rs)

<* How and when interaction happens. Rust: `egui::style::Interaction`. *>
struct Interaction
{
	<*
	 How close a widget must be to the mouse to have a chance to register as a click or drag.
	 If this is larger than zero, it gets easier to hit widgets, which is important for e.g. touch screens.
	*>
	float interact_radius;
	<* Radius of the interactive area of the side of a window during drag-to-resize. *>
	float resize_grab_radius_side;
	<* Radius of the interactive area of the corner of a window during drag-to-resize. *>
	float resize_grab_radius_corner;
	<* If `false`, tooltips will show up anytime you hover anything, even if mouse is still moving. *>
	bool show_tooltips_only_when_still;
	<* Delay in seconds before showing tooltips after the mouse stops moving. *>
	float tooltip_delay;
	<*
	 If you have waited for a tooltip and then hover some other widget within this many seconds, then show the
	 new tooltip right away, skipping `tooltip_delay`. This lets the user quickly move over some dead space to
	 hover the next thing.
	*>
	float tooltip_grace_time;
	<* Can you select the text on a `Label` by default? *>
	bool selectable_labels;
	<*
	 Can the user select text that span multiple labels?
	 The default is `true`, but text selection can be slightly glitchy, so you may want to disable it.
	*>
	bool multi_widget_text_select;
}

<*
 A hover highlight that appears after a delay and then fades in.

 This avoids distracting flashes when the pointer merely passes over something, such as the resize line between
 two panels.

 The delay is primarily intended for large highlights, i.e. ones that cover a lot of the screen (like a resize
 line along a whole panel), where flashing is distracting. Small highlights, like on a button, should usually
 show right away.

 The fade-in takes `Style.animation_time`. See `Ui.delayed_highlight`.
 Rust: `egui::style::DelayedHighlight`.
*>
struct DelayedHighlight
{
	<* How long the pointer must rest on the thing before the highlight starts to appear, in seconds. *>
	float delay;
	<* The easing curve of the fade-in. *>
	Easing easing;
}

<*
 How visible the highlight is (0-1), given how long the thing has been hovered (`hover_duration` seconds),
 with a fade-in over `fade_in_time`. Rust: `DelayedHighlight::strength`.
*>
fn float DelayedHighlight.strength(&self, float fade_in_time, float hover_duration)
{
	float t = hover_duration - self.delay;
	if (t < 0.0f) return 0.0f;
	if (fade_in_time <= 0.0f) return 1.0f;
	return self.easing.apply(math::min(t / fade_in_time, 1.0f));
}

<* How a highlight from `Ui.delayed_highlight` disappears when the thing is no longer hovered. Rust: `egui::style::FadeOut`. *>
enum FadeOut : char
{
	<* Disappear right away. *>
	INSTANT,
	<* Fade out over `Style.animation_time`. *>
	ANIMATED,
}

<* Constructors of `DelayedHighlight`. *>
module egui::delayed_highlight;
import egui, emath, ecolor, epaint;

<* No delay, quadratic-in easing. Rust: `DelayedHighlight::default`. *>
fn DelayedHighlight default_() => { 0.0f, QUADRATIC_IN };

<*
 Fade from `idle` towards `highlighted`, by the strength from `Ui.delayed_highlight`.
 If `idle` is invisible, only the color fades in, so the line doesn't grow from zero width.
 Rust: `DelayedHighlight::fade_stroke`.
*>
fn Stroke fade_stroke(Stroke idle, Stroke highlighted, float strength)
{
	if (strength <= 0.0f) return idle;
	if (idle.is_empty()) return ((Stroke){ highlighted.width, color32::TRANSPARENT }).lerp(highlighted, strength);
	return idle.lerp(highlighted, strength);
}

module egui;
import emath, ecolor, epaint, std::math @norecurse, std::io;

// ---------------------------------------------------------------------------
// WidgetVisuals, Widgets (style/widget_visuals.rs)

<* The visuals of a widget in one state (inactive, hovered, ...). bg = background, fg = foreground. Rust: `egui::style::WidgetVisuals`. *>
struct WidgetVisuals
{
	<*
	 Background color of widgets that must have a background fill, such as the slider background, a checkbox
	 background, or a radio button background. Must never be `TRANSPARENT`.
	*>
	Color32 bg_fill;
	<* Background color of widgets that can _optionally_ have a background fill, such as buttons. May be `TRANSPARENT`. *>
	Color32 weak_bg_fill;
	<*
	 For surrounding rectangle of things that need it, like buttons, the box of the checkbox, etc.
	 Should maybe be called `frame_stroke`.
	*>
	Stroke bg_stroke;
	<* Button frames etc. *>
	CornerRadius corner_radius;
	<* Stroke and text color of the interactive part of a component (button text, slider grab, check-mark, ...). *>
	Stroke fg_stroke;
	<*
	 Make the frame this much larger.

	 The problem with "expanding" widgets is that they now want to paint outside their own bounds, which then
	 requires all parent UIs to have proper margins.

	 It also means hovered things are no longer properly aligned with every other widget.
	*>
	float expansion;
}

<* The color of text and icons. *>
fn Color32 WidgetVisuals.text_color(&self) => self.fg_stroke.color;

<* The visuals of widgets for different states of interaction. Rust: `egui::style::Widgets`. *>
struct Widgets
{
	<*
	 The style of a widget that you cannot interact with.
	 `noninteractive.bg_stroke` is the outline of windows, `noninteractive.bg_fill` is the background color of
	 windows and `noninteractive.fg_stroke` is the normal text color.
	*>
	WidgetVisuals noninteractive;
	<* The style of an interactive widget, such as a button, at rest. *>
	WidgetVisuals inactive;
	<*
	 The style of an interactive widget while you hover it, or when it is highlighted.
	 See `Response.hovered`, `Response.highlighted` and `Response.highlight`.
	*>
	WidgetVisuals hovered;
	<* The style of an interactive widget as you are clicking or dragging it. *>
	WidgetVisuals active;
	<* The style of a button that has an open menu beneath it (e.g. a combo-box). *>
	WidgetVisuals open;
}

<* Pick the visuals for a widget's current state. Rust: `Widgets::style`. *>
fn WidgetVisuals* Widgets.style(&self, Response* response)
{
	if (!response.sense.interactive()) return &self.noninteractive;
	if (response.is_pointer_button_down_on() || response.has_focus() || response.clicked()) return &self.active;
	if (response.hovered() || response.highlighted()) return &self.hovered;
	return &self.inactive;
}

<* Constructors of `Widgets` (Rust: `Widgets::...`). *>
module egui::widgets;
import egui, emath, ecolor, epaint;

<* The widget visuals of the dark theme. Rust: `Widgets::dark` (values of this port's theme). *>
fn Widgets dark()
{
	return {
		.noninteractive = { color32::from_gray(27), color32::from_gray(27), { 1, color32::from_gray(60) }, corner_radius::same(2), { 1, color32::from_gray(140) }, 0 },
		.inactive = { color32::from_gray(60), color32::from_gray(60), { 0, { 0, 0, 0, 0 } }, corner_radius::same(2), { 1, color32::from_gray(180) }, 0 },
		.hovered = { color32::from_gray(70), color32::from_gray(70), { 1, color32::from_gray(150) }, corner_radius::same(3), { 1.5f, color32::from_gray(240) }, 1 },
		.active = { color32::from_gray(55), color32::from_gray(55), { 1, color32::WHITE }, corner_radius::same(2), { 2, color32::WHITE }, 1 },
		.open = { color32::from_gray(27), color32::from_gray(45), { 1, color32::from_gray(60) }, corner_radius::same(2), { 1, color32::from_gray(210) }, 0 },
	};
}
<* The widget visuals of the light theme. Rust: `Widgets::light`. *>
fn Widgets light()
{
	return {
		.noninteractive = { color32::from_gray(248), color32::from_gray(248), { 1, color32::from_gray(190) }, corner_radius::same(2), { 1, color32::from_gray(80) }, 0 },
		.inactive = { color32::from_gray(230), color32::from_gray(230), { 0, { 0, 0, 0, 0 } }, corner_radius::same(2), { 1, color32::from_gray(60) }, 0 },
		.hovered = { color32::from_gray(220), color32::from_gray(220), { 1, color32::from_gray(105) }, corner_radius::same(3), { 1.5f, color32::BLACK }, 1 },
		.active = { color32::from_gray(165), color32::from_gray(165), { 1, color32::BLACK }, corner_radius::same(2), { 2, color32::BLACK }, 1 },
		.open = { color32::from_gray(220), color32::from_gray(220), { 1, color32::from_gray(160) }, corner_radius::same(2), { 1, color32::BLACK }, 0 },
	};
}
<* Rust: `Widgets::default` (= `dark`). *>
fn Widgets default_() => dark();

module egui;
import emath, ecolor, epaint, std::math @norecurse, std::io;

// ---------------------------------------------------------------------------
// Selection, TextCursorStyle, CodeVisuals, ImeComposition

<* Selected text, selected elements etc. Rust: `egui::style::Selection`. *>
struct Selection
{
	<* Background color behind selected text and other selectable buttons. *>
	Color32 bg_fill;
	<* Color of selected text. *>
	Stroke stroke;
}

<* Look and feel of the text cursor. Rust: `egui::style::TextCursorStyle`. *>
struct TextCursorStyle
{
	<* The color and width of the text cursor. *>
	Stroke stroke;
	<* Show where the text cursor would be if you clicked? *>
	bool preview;
	<* Should the cursor blink? *>
	bool blink;
	<* When blinking, this is how long the cursor is visible. *>
	float on_duration;
	<* When blinking, this is how long the cursor is invisible. *>
	float off_duration;
}

<*
 How code-styled monospaced labels look, e.g. `RichText.code`. Also known as `pre` or `code` blocks, after the
 HTML tags. Rust: `egui::style::CodeVisuals`.
*>
struct CodeVisuals
{
	<* Background color behind the code. *>
	Color32 bg_color;
	<* Outline of the background, painted inside its edge. *>
	Stroke stroke;
	<* Is `text_color` set (Rust: `Option<Color32>`)? *>
	bool has_text_color;
	<* Text color of the code. If not set (the default), code uses the same color as other text. *>
	Color32 text_color;
	<* Corner radius of the background. *>
	CornerRadius corner_radius;
	<*
	 Inner margin: the space between the code text and the edges of the background.
	 A positive margin makes the background bigger than the text.

	 The left and right margins take up space in the layout, so the background never overlaps neighboring text.
	 The top and bottom margins are only visual: they do not affect the layout.
	 Negative top and bottom margins keep the code backgrounds on adjacent rows apart.
	*>
	Margin margin;
}

<* Visual style for IME (pre-edit) composition. Rust: `egui::style::ImeComposition`. *>
struct ImeComposition
{
	<* Stroke used to underline the actively composed segment. *>
	Stroke active_underline_stroke;
	<* Stroke used to underline those non-active segments. *>
	Stroke inactive_underline_stroke;
	<*
	 If `true`, IME (Input Method Editor) composition (preedit) text is rendered the legacy way: visually
	 indistinguishable from a text selection, with the cursor always shown at the end of the composition.

	 If `false`, egui renders proper IME composition visuals: the cursor position inside the composition is
	 shown, and the active conversion segment is highlighted (using the strokes configured above) distinctly
	 from the rest of the composition. This makes composing Chinese, Japanese and Korean text much clearer.

	 The legacy visuals have known shortcomings, but the new visuals are not yet fully reliable on every
	 platform either (e.g. `winit` reports an incorrect cursor position for Korean IMEs on Windows), so this
	 remains configurable.

	 Defaults to `true` on Windows (because of the aforementioned `winit` bug) and to `false` everywhere else.
	*>
	bool legacy_visuals;
}

<* Constructors of `Selection`. *>
module egui::selection;
import egui, emath, ecolor, epaint;
<* Rust: `Selection::dark` (private in Rust). *>
fn Selection dark() => { color32::from_rgb(0, 92, 128), { 1, color32::from_rgb(192, 222, 255) } };
<* Rust: `Selection::light` (private in Rust). *>
fn Selection light() => { color32::from_rgb(144, 209, 255), { 1, color32::from_rgb(0, 83, 125) } };
<* Rust: `Selection::default` (= dark). *>
fn Selection default_() => dark();

<* Constructors of `TextCursorStyle`. *>
module egui::text_cursor_style;
import egui, emath, ecolor, epaint;
<* Rust: `TextCursorStyle::default`. *>
fn TextCursorStyle default_() => { { 2, color32::from_rgb(192, 222, 255) }, false, true, 0.5f, 0.5f };

<* Constructors of `CodeVisuals` (Rust: `CodeVisuals::...`). *>
module egui::code_visuals;
import egui, emath, ecolor, epaint;
<* The default for dark mode. Rust: `CodeVisuals::dark`. *>
fn CodeVisuals dark() => { .bg_color = color32::from_gray(48), .corner_radius = corner_radius::same(1), .margin = { 2, 2, -1, -1 } };
<* The default for light mode. Rust: `CodeVisuals::light`. *>
fn CodeVisuals light()
{
	CodeVisuals c = dark();
	c.bg_color = color32::from_gray(230);
	return c;
}
<* Rust: `CodeVisuals::default` (= dark). *>
fn CodeVisuals default_() => dark();

<* Constructors of `ImeComposition`. *>
module egui::ime_composition;
import egui, emath, ecolor, epaint;
<* Rust: `ImeComposition::dark` (crate-visible in Rust). *>
fn ImeComposition dark()
{
	Stroke active = { 2, color32::from_rgb(192, 222, 255) };
	return { active, { active.width, active.color.linear_multiply(0.5f) }, env::WIN32 };
}
<* Rust: `ImeComposition::light` (crate-visible in Rust). *>
fn ImeComposition light()
{
	Stroke active = { 2, color32::from_rgb(0, 83, 125) };
	return { active, { active.width, active.color.linear_multiply(0.5f) }, env::WIN32 };
}
<* Rust: `ImeComposition::default` (= dark). *>
fn ImeComposition default_() => dark();

module egui;
import emath, ecolor, epaint, std::math @norecurse, std::io;

// ---------------------------------------------------------------------------
// GridStyle, TableStyle (style/grid_style.rs, style/table_style.rs)

<*
 How a `Grid` looks.

 The space between cells comes from `Spacing.item_spacing`, unless overridden with `Grid.cell_margin`.

 Use the accessors on `Visuals`, like `Visuals.grid_stripe_fill`, to read the fields that fall back to other
 colors. Rust: `egui::style::GridStyle`.
*>
struct GridStyle
{
	<* Give odd rows the `stripe_fill` background? Can be overridden per grid with `Grid.striped`. *>
	bool striped;
	<* Is `stripe_fill` set (Rust: `Option<Color32>`)? *>
	bool has_stripe_fill;
	<* Background of odd rows in a striped grid. Defaults to `Visuals.faint_bg_color`. *>
	Color32 stripe_fill;
}

<*
 How tables look. Used by `egui_extras::Table`. For `Grid`, see `GridStyle`.

 Use the accessors on `Visuals`, like `Visuals.table_stripe_fill`, to read the fields that fall back to other
 colors.

 For table widgets: each cell has an inner rect for its contents, and an outer rect: the inner rect plus
 `cell_margin`. The lines are between the outer rects, so their widths take up space. They are not part of any
 cell, row, or column. There are no lines on the outer edges of the table: the outline is there instead.
 Rust: `egui::style::TableStyle`.
*>
struct TableStyle
{
	<*
	 Give odd rows the `stripe_fill` background?
	 The header counts as row 0, so with a header the first body row is striped. Can be overridden per table.
	*>
	bool striped;
	<* Is `stripe_fill` set (Rust: `Option<Color32>`)? *>
	bool has_stripe_fill;
	<* Background of odd rows in a striped table. Defaults to `Visuals.faint_bg_color`. *>
	Color32 stripe_fill;
	<* Background of the header row. *>
	Color32 header_fill;
	<* Is `hovered_row_fill` set? *>
	bool has_hovered_row_fill;
	<* Background of the row under the mouse pointer, in a table that highlights it. Defaults to the hovered `WidgetVisuals.bg_fill`. *>
	Color32 hovered_row_fill;
	<* Is `selected_row_fill` set? *>
	bool has_selected_row_fill;
	<* Background of selected rows. Defaults to `Selection.bg_fill`. *>
	Color32 selected_row_fill;
	<*
	 The width and color of the outline around the whole table.
	 Like `Frame.stroke`, the width of the stroke takes up space in the parent `Ui`, so a thicker stroke makes
	 the table take up more space.
	*>
	Stroke outer_stroke;
	<*
	 Corner radius of `outer_stroke`. The row fills are rounded to match in the corners of the table.

	 `egui_extras::Table` only rounds the fills of the top row, and of the last row of `TableBody::rows` and
	 `TableBody::heterogeneous_rows`. The fills of a last row added with `TableBody::row`, and of rows scrolled
	 to the edge of the table, keep square corners, which can stick out of a rounded outline.
	*>
	CornerRadius corner_radius;
	<*
	 Line between the header and the body.
	 Like all the lines of a table, its width takes up space: it is between the outer rects of the cells on its
	 two sides. The row fills do not cover it.
	*>
	Stroke header_stroke;
	<* Lines between the rows of the body. The width takes up space, like `header_stroke`, and the row fills do not cover it. *>
	Stroke row_stroke;
	<*
	 Lines between the columns. The width takes up space, like `header_stroke`.
	 The lines are painted on top of the row fills, which span the whole row.

	 If the column to the left of the line is resizable, this is ignored and `resize_stroke` is used instead.
	*>
	Stroke column_stroke;
	<* Is `resize_stroke` set? *>
	bool has_resize_stroke;
	<*
	 Line that shows where a resizable column can be dragged, when not hovered or dragged.

	 It takes the place of `column_stroke` between a resizable column and the next, and its width takes up space
	 like that of the other lines. The highlighted width when hovered or dragged takes up no extra space.
	 After the last column, the line is on the edge of the table, and takes up no space.

	 Pass it to `Ui.resize_line_stroke` to highlight it like a panel splitter.

	 Defaults to the non-interactive `WidgetVisuals.bg_stroke`.
	*>
	Stroke resize_stroke;
	<*
	 Space around the contents of each cell: between its inner and its outer rect.
	 Tables put no other space between their cells, except for the lines, so this is also the space between the
	 contents of neighboring cells.
	*>
	Margin cell_margin;
}

<* Constructors of `GridStyle` and `TableStyle`. *>
module egui::grid_style;
import egui, emath, ecolor, epaint;
<* Rust: `GridStyle::default`. *>
fn GridStyle default_() => {};

module egui::table_style;
import egui, emath, ecolor, epaint;
<* Rust: `TableStyle::default`. *>
fn TableStyle default_() => { .striped = true, .cell_margin = margin::symmetric(4, 2) };

module egui;
import emath, ecolor, epaint, std::math @norecurse, std::io;

// ---------------------------------------------------------------------------
// HandleShape, NumericColorSpace (style/visuals.rs)

<* The variant of a `HandleShape`. *>
enum HandleShapeKind : char
{
	<* Circular handle. *>
	CIRCLE,
	<* Rectangular handle. *>
	RECT,
}

<* Shape of the handle for sliders and similar widgets. Rust: `egui::style::HandleShape`. *>
struct HandleShape
{
	HandleShapeKind kind;
	<* Aspect ratio (width / height) of the rectangle, for `RECT`. Set to < 1.0 to make it narrower. *>
	float aspect_ratio;
}

<* Constructors of `HandleShape`. *>
module egui::handle_shape;
import egui, emath, ecolor, epaint;
<* Rust: `HandleShape::Circle`. *>
fn HandleShape circle() => { CIRCLE, 0 };
<* Rust: `HandleShape::Rect { aspect_ratio }`. *>
fn HandleShape rect(float aspect_ratio) => { RECT, aspect_ratio };

module egui;
import emath, ecolor, epaint, std::math @norecurse, std::io;

<* How color values are shown in color pickers. Rust: `egui::style::NumericColorSpace`. *>
enum NumericColorSpace : char
{
	<* RGB is 0-255 in gamma space. Alpha is 0-255 in linear space. *>
	GAMMA_BYTE,
	<* 0-1 in linear space. *>
	LINEAR,
}

<* Rust: `impl Display for NumericColorSpace`: "U8" or "F". *>
fn sz? NumericColorSpace.to_format(&self, Formatter* f) @dynamic => f.print(*self == GAMMA_BYTE ? "U8" : "F");

<* A button that toggles between the two; marks the response changed on click. Rust: `NumericColorSpace::toggle_button_ui`. *>
fn Response NumericColorSpace.toggle_button_ui(&self, Ui* ui)
{
	String tooltip = *self == GAMMA_BYTE ? "Showing color values in 0-255 gamma space" : "Showing color values in 0-1 linear space";
	Response response = button::new(*self == GAMMA_BYTE ? "U8" : "F").ui(ui).on_hover_text(tooltip);
	if (response.clicked())
	{
		*self = *self == GAMMA_BYTE ? LINEAR : GAMMA_BYTE;
		response.mark_changed();
	}
	return response;
}

// ---------------------------------------------------------------------------
// Visuals (style/visuals.rs)

<*
 Controls the visual style (colors etc) of egui. Rust: `egui::style::Visuals`.

 You can change the visuals of a `Ui` with `Ui.visuals_mut` and of everything with `Context.set_visuals_of`.
 If you want to change fonts, use `Context.set_fonts` instead.

 Rust's `Option<..>` fields are a value plus a `has_..` flag; where Rust also has a method of the same name
 (`text_edit_bg_color`, `weak_text_color`, `interact_cursor`), the field carries a trailing `_`.
*>
struct Visuals
{
	<*
	 If true, the visuals are overall dark with light text. If false, the visuals are overall light with dark text.
	 NOTE: setting this does very little by itself, this is more to provide a convenient summary of the rest of
	 the settings.
	*>
	bool dark_mode;
	<* Controls how we render text. The `max_texture_side` is ignored and overruled by `RawInput.max_texture_side`. *>
	TextOptions text_options;
	<* Is `override_text_color` set? *>
	bool has_override_text_color;
	<*
	 Override default text color for all text. This is great for setting the color of text for any widget.

	 If not set (default), then the text color will be the same as the foreground stroke color
	 (`WidgetVisuals.fg_stroke`) and will depend on whether or not the widget is being interacted with.
	*>
	Color32 override_text_color;
	<* How strong "weak" text is. Ignored if `weak_text_color_` is set. *>
	float weak_text_alpha;
	<* Is `weak_text_color_` set? *>
	bool has_weak_text_color;
	<* Color of "weak" text. If not set, the color is `text_color()` multiplied by `weak_text_alpha`. (Rust: field `weak_text_color`) *>
	Color32 weak_text_color_;
	<* Visual styles of widgets. *>
	Widgets widgets;
	<* Selected text and items. *>
	Selection selection;
	<* IME pre-edit text. *>
	ImeComposition ime_composition;
	<* The color used for `Hyperlink`. *>
	Color32 hyperlink_color;
	<* Something just barely different from the background color. The default `TableStyle.stripe_fill`. *>
	Color32 faint_bg_color;
	<*
	 Very dark or light color (for corresponding theme). Used as the background of text edits, scroll bars and
	 others things that needs to look different from other interactive stuff.
	*>
	Color32 extreme_bg_color;
	<* Is `text_edit_bg_color_` set? *>
	bool has_text_edit_bg_color;
	<* The background color of `TextEdit`. Defaults to `extreme_bg_color`. (Rust: field `text_edit_bg_color`) *>
	Color32 text_edit_bg_color_;
	<* How code-styled monospaced labels look, e.g. `RichText.code`. Also known as `pre` or `code` blocks, after the HTML tags. *>
	CodeVisuals code;
	<* Legacy: same as `code.bg_color` by default. *>
	Color32 code_bg_color;
	<* A good color for warning text (e.g. orange). *>
	Color32 warn_fg_color;
	<* A good color for error text (e.g. red). *>
	Color32 error_fg_color;
	<* Rounding of windows. *>
	CornerRadius window_corner_radius;
	<* Shadow of windows. *>
	Shadow window_shadow;
	<* Background of windows. *>
	Color32 window_fill;
	<* Outline of windows. *>
	Stroke window_stroke;
	<* Highlight the topmost window. *>
	bool window_highlight_topmost;
	<* Rounding of menus. *>
	CornerRadius menu_corner_radius;
	<* Panel background color. *>
	Color32 panel_fill;
	<* Shadow of popups and tooltips. *>
	Shadow popup_shadow;
	<* Size of the resize handle. *>
	float resize_corner_size;
	<* How the text cursor acts. *>
	TextCursorStyle text_cursor;
	<* How a `Grid` looks. *>
	GridStyle grid;
	<* How tables look. Used by `egui_extras::Table`. For `Grid`, see `grid`. *>
	TableStyle table;
	<*
	 Unused. Kept only for backwards compatibility (deprecated in Rust).
	 Used to allow widgets to paint this much outside the scroll area rect. Setting it now has no effect.
	 Use `ScrollStyle.content_margin` instead.
	*>
	float clip_rect_margin;
	<* Show a background behind buttons. *>
	bool button_frame;
	<* Show a background behind collapsing headers. *>
	bool collapsing_header_frame;
	<* Draw a vertical line left of indented region, in e.g. `CollapsingHeader`. *>
	bool indent_has_left_vline;
	<*
	 Stripe all grids and tables. Grids and tables are striped if this is set, regardless of `GridStyle.striped`
	 in `grid` and `TableStyle.striped` in `table`. Deprecated in Rust: use `grid.striped` / `table.striped`.
	*>
	bool striped;
	<*
	 Show trailing color behind the circle of a `Slider`. Default is OFF.
	 Enabling this will affect ALL sliders, and can be enabled/disabled per slider with `Slider.trailing_fill`.
	*>
	bool slider_trailing_fill;
	<*
	 Shape of the handle for sliders and similar widgets.
	 Changing this will affect ALL sliders, and can be enabled/disabled per slider with `Slider.handle_shape`.
	*>
	HandleShape handle_shape;
	<* Is `interact_cursor_` set? *>
	bool has_interact_cursor;
	<*
	 Should the cursor change when the user hovers over an interactive/clickable item?

	 This is consistent with a lot of browser-based applications (vscode, github all turn your cursor into
	 `CursorIcon.POINTING_HAND` when a button is hovered) but it is inconsistent with native UI toolkits.
	 (Rust: field `interact_cursor`)
	*>
	CursorIcon interact_cursor_;
	<* Show a spinner when loading an image. *>
	bool image_loading_spinners;
	<* How to display numeric color values. *>
	NumericColorSpace numeric_color_space;
	<* How much to modify the alpha of a disabled widget. *>
	float disabled_alpha;
}

<* Visuals of non-interactive widgets. Rust: `Visuals::noninteractive`. *>
fn WidgetVisuals* Visuals.noninteractive(&self) => &self.widgets.noninteractive;
<* Non-interactive (normal) text color. Rust: `Visuals::text_color`. *>
fn Color32 Visuals.text_color(&self) => self.has_override_text_color ? self.override_text_color : self.widgets.noninteractive.text_color();
<* Color of de-emphasized text. Rust: `Visuals::weak_text_color`. *>
fn Color32 Visuals.weak_text_color(&self) => self.has_weak_text_color ? self.weak_text_color_ : self.text_color().gamma_multiply(self.weak_text_alpha);
<* Color of strong text. Rust: `Visuals::strong_text_color`. *>
fn Color32 Visuals.strong_text_color(&self) => self.widgets.active.text_color();
<* Background of text edits. Rust: `Visuals::text_edit_bg_color`. *>
fn Color32 Visuals.text_edit_bg_color(&self) => self.has_text_edit_bg_color ? self.text_edit_bg_color_ : self.extreme_bg_color;
<* The cursor to show over interactive widgets, if any. Rust: `Visuals::interact_cursor` (a field there). *>
fn CursorIcon? Visuals.interact_cursor(&self) => self.has_interact_cursor ? self.interact_cursor_ : NO_INTERACT_CURSOR~;
<*
 Should a `Grid` be striped by default? True if `GridStyle.striped` of `grid` or the deprecated `striped` is set.
 Rust: `Visuals::grid_striped`.
*>
fn bool Visuals.grid_striped(&self) => self.grid.striped || self.striped;
<* `GridStyle.stripe_fill` of `grid`, or its default. Rust: `Visuals::grid_stripe_fill`. *>
fn Color32 Visuals.grid_stripe_fill(&self) => self.grid.has_stripe_fill ? self.grid.stripe_fill : self.faint_bg_color;
<*
 Should tables be striped by default? True if `TableStyle.striped` of `table` or the deprecated `striped` is set.
 Rust: `Visuals::table_striped`.
*>
fn bool Visuals.table_striped(&self) => self.table.striped || self.striped;
<* `TableStyle.stripe_fill` of `table`, or its default. Rust: `Visuals::table_stripe_fill`. *>
fn Color32 Visuals.table_stripe_fill(&self) => self.table.has_stripe_fill ? self.table.stripe_fill : self.faint_bg_color;
<* `TableStyle.hovered_row_fill`, or its default. Rust: `Visuals::table_hovered_row_fill`. *>
fn Color32 Visuals.table_hovered_row_fill(&self) => self.table.has_hovered_row_fill ? self.table.hovered_row_fill : self.widgets.hovered.bg_fill;
<* `TableStyle.selected_row_fill`, or its default. Rust: `Visuals::table_selected_row_fill`. *>
fn Color32 Visuals.table_selected_row_fill(&self) => self.table.has_selected_row_fill ? self.table.selected_row_fill : self.selection.bg_fill;
<* `TableStyle.resize_stroke`, or its default. Rust: `Visuals::table_resize_stroke`. *>
fn Stroke Visuals.table_resize_stroke(&self) => self.table.has_resize_stroke ? self.table.resize_stroke : self.widgets.noninteractive.bg_stroke;
<*
 Returns a "disabled" version of the given color: this modifies the opacity of the color
 (by `disabled_alpha`). If this is undesirable use `gray_out`. Rust: `Visuals::disable`.
*>
fn Color32 Visuals.disable(&self, Color32 color) => color.gamma_multiply(self.disabled_alpha);
<* The color things fade towards, e.g. when disabled. *>
fn Color32 Visuals.fade_out_to_color(&self) => self.widgets.noninteractive.weak_bg_fill;
<* Returns a "grayed out" version of the given color (tinted towards the background). Rust: `Visuals::gray_out`. *>
fn Color32 Visuals.gray_out(&self, Color32 color) => ecolor::tint_color_towards(color, self.widgets.noninteractive.weak_bg_fill);

<* NO_INTERACT_CURSOR: `Visuals.interact_cursor` is not set (Rust: `None`). *>
excuse NO_INTERACT_CURSOR;

<* Constructors of `Visuals` (Rust: `Visuals::...`). *>
module egui::visuals;
import egui, emath, ecolor, epaint;

<* Default dark theme. Rust: `Visuals::dark`. *>
fn Visuals dark()
{
	TextOptions text_options = epaint::TEXT_OPTIONS_DEFAULT;
	text_options.color_transfer_function = font_color_transfer_function::DARK_MODE_DEFAULT;
	return {
		.dark_mode = true,
		.text_options = text_options,
		.weak_text_alpha = 0.6f,
		.widgets = widgets::dark(),
		.selection = selection::dark(),
		.ime_composition = ime_composition::dark(),
		.hyperlink_color = color32::from_rgb(90, 170, 255),
		.faint_bg_color = color32::from_additive_luminance(5),
		.extreme_bg_color = color32::from_gray(10),
		.code = code_visuals::dark(),
		.code_bg_color = color32::from_gray(48), // = `code.bg_color` (Rust: `CodeVisuals::dark`)
		.warn_fg_color = color32::from_rgb(255, 143, 0),
		.error_fg_color = color32::from_rgb(255, 0, 0),
		.window_corner_radius = corner_radius::same(6),
		.window_shadow = { { 10, 20 }, 15, 0, color32::from_black_alpha(96) },
		.window_fill = color32::from_gray(27),
		.window_stroke = { 1, color32::from_gray(60) },
		.window_highlight_topmost = true,
		.menu_corner_radius = corner_radius::same(6),
		.panel_fill = color32::from_gray(27),
		.popup_shadow = { { 6, 10 }, 8, 0, color32::from_black_alpha(96) },
		.resize_corner_size = 12,
		.text_cursor = text_cursor_style::default_(),
		.grid = grid_style::default_(),
		.table = table_style::default_(),
		.clip_rect_margin = 3,
		.button_frame = true,
		.collapsing_header_frame = false,
		.indent_has_left_vline = true,
		.striped = false,
		.slider_trailing_fill = false,
		.handle_shape = handle_shape::rect(0.75f),
		.image_loading_spinners = true,
		.numeric_color_space = GAMMA_BYTE,
		.disabled_alpha = 0.5f,
	};
}
<* The default light theme. Rust: `Visuals::light`. *>
fn Visuals light()
{
	Visuals v = visuals::dark();
	v.dark_mode = false;
	v.text_options.color_transfer_function = font_color_transfer_function::LIGHT_MODE_DEFAULT;
	v.widgets = widgets::light();
	v.selection = selection::light();
	v.ime_composition = ime_composition::light();
	v.hyperlink_color = color32::from_rgb(0, 155, 255);
	v.faint_bg_color = color32::from_additive_luminance(5);
	v.extreme_bg_color = color32::WHITE;
	v.code = code_visuals::light();
	v.code_bg_color = color32::from_gray(230);
	v.warn_fg_color = color32::from_rgb(255, 100, 0);
	v.error_fg_color = color32::from_rgb(255, 0, 0);
	v.window_shadow = { { 10, 20 }, 15, 0, color32::from_black_alpha(25) };
	v.window_fill = color32::from_gray(248);
	v.window_stroke = { 1, color32::from_gray(190) };
	v.panel_fill = color32::from_gray(248);
	v.popup_shadow = { { 6, 10 }, 8, 0, color32::from_black_alpha(25) };
	v.text_cursor.stroke = { 2, color32::from_rgb(0, 83, 125) };
	return v;
}
<* Rust: `Visuals::default` (= dark). *>
fn Visuals default_() => dark();

module egui;
import emath, ecolor, epaint, std::math @norecurse, std::io;

// ---------------------------------------------------------------------------
// DebugOptions (style/debug_options.rs)

<* Options for help debugging egui by adding extra visualization. Rust: `egui::style::DebugOptions`. *>
struct DebugOptions
{
	<*
	 Show information about widgets on hover. Useful for figuring out where some UI is being created.
	 (Rust shows the callstack; only in debug builds.)
	*>
	bool debug_on_hover;
	<* Like `debug_on_hover`, but for the current widget on hover if all modifier keys are pressed down. *>
	bool debug_on_hover_with_all_modifiers;
	<* If we show the hover ui, include where the next widget is placed. *>
	bool hover_shows_next;
	<* Show which widgets make their parent wider. *>
	bool show_expand_width;
	<* Show which widgets make their parent higher. *>
	bool show_expand_height;
	<* Debug resizing. *>
	bool show_resize;
	<* Show an overlay on all interactive widgets. *>
	bool show_interactive_widgets;
	<* Show interesting widgets under the mouse cursor. *>
	bool show_widget_hits;
	<* Show a warning if the same `Rect` had different `Id` and the same parent `Id` on the previous frame. *>
	bool warn_if_rect_changes_id;
	<* Is `consecutive_multipass_warning_cutoff` set (Rust: `Option<usize>`)? Not set turns the warning off. *>
	bool has_consecutive_multipass_warning_cutoff;
	<*
	 Show a warning if `Context.request_discard` has been called this many frames in a row.
	 Multi-pass frames are expensive, so this is likely a bug. Default is 3.
	*>
	usz consecutive_multipass_warning_cutoff;
	<* If true, highlight widgets that are not aligned to the GUI rounding grid (`emath` `GuiRounding`). *>
	bool show_unaligned;
	<*
	 Highlight the currently focused widget. This is useful when some widget has a invisible focus (e.g. when a
	 widget is using `Sense::click()` when it should be using `Sense::CLICK`) and you need to find which one it is.
	*>
	bool show_focused_widget;
}

<* Constructors of `DebugOptions`. *>
module egui::debug_options;
import egui, emath, ecolor, epaint;
<* Rust: `DebugOptions::default`. *>
fn DebugOptions default_()
	=> { .has_consecutive_multipass_warning_cutoff = true, .consecutive_multipass_warning_cutoff = 3, .show_unaligned = env::COMPILER_SAFE_MODE };

module egui;
import emath, ecolor, epaint, std::math @norecurse, std::io;

// ---------------------------------------------------------------------------
// Style (style/mod.rs)

<*
 Specifies the look and feel of egui. Rust: `egui::Style`.

 You can change the visuals of a `Ui` with `Ui.style_mut` and of everything with `Context.set_style_of`.
 To choose between dark and light style, use `Context.set_theme`.
 If you want to change fonts, use `Context.set_fonts` instead.

 Rust's `Option<..>` fields are a value plus a `has_..` flag.
*>
struct Style
{
	<*
	 If set this will change the default `TextStyle` for all widgets.
	 On most widgets you can also set an explicit text style, which will take precedence over this.
	*>
	TextStyle override_text_style;
	<* Is `override_text_style` set? *>
	bool has_override_text_style;
	<*
	 If set this will change the font family and size for all widgets (wins over `override_text_style`).
	 On most widgets you can also set an explicit text style, which will take precedence over this.
	*>
	FontId override_font_id;
	<* Is `override_font_id` set? *>
	bool has_override_font_id;
	<* How to vertically align text. Without it, the alignment depends on the current layout. *>
	Align override_text_valign;
	<* Is `override_text_valign` set? *>
	bool has_override_text_valign;
	<*
	 The `FontFamily` and size you want to use for a specific `TextStyle`, indexed by `TextStyle` ordinal.
	 The most convenient way to look something up in this is to use `TextStyle.resolve`.
	*>
	FontId[TextStyle::len] text_styles;
	<* The style to use for `DragValue` text. *>
	TextStyle drag_value_text_style;
	<* How to format numbers as strings, e.g. in a `DragValue`. You can override this to e.g. add thousands separators. *>
	NumberFormatter number_formatter;
	<*
	 If set, labels, buttons, etc. will use this to determine whether to wrap or truncate the text at the right
	 edge of the `Ui` they are in, or to extend it. If not set (the default), follow the layout (which may wrap).
	*>
	TextWrapMode wrap_mode;
	<* Is `wrap_mode` set (else it depends on the layout)? *>
	bool has_wrap_mode;
	<* Sizes and distances between widgets. *>
	Spacing spacing;
	<* How and when interaction happens. *>
	Interaction interaction;
	<* Colors etc. *>
	Visuals visuals;
	<* How many seconds a typical animation should last. *>
	float animation_time;
	<*
	 How large hover highlights appear, e.g. on the resize line between panels.
	 Note that the cursor icon is still changed immediately. See `DelayedHighlight`.
	*>
	DelayedHighlight hover_highlight;
	<* Options to help debug why egui behaves strangely. *>
	DebugOptions debug;
	<* Legacy: false = never wrap by default (as `wrap_mode` EXTEND). *>
	bool wrap;
	<* Show tooltips explaining `DragValue`s etc when hovered. This only affects a few egui widgets. *>
	bool explanation_tooltips;
	<* Show the URL of hyperlinks in a tooltip when hovered. *>
	bool url_in_tooltip;
	<* If true and scrolling is enabled for only one direction, allow horizontal scrolling without pressing shift. *>
	bool always_scroll_the_only_direction;
	<* The animation that should be used when scrolling a `ScrollArea` using e.g. `Ui.scroll_to_rect`. *>
	ScrollAnimation scroll_animation;
}

<* The font of a text style. Rust: `text_style.resolve(style)`. *>
fn FontId Style.text_style_font(&self, TextStyle ts) => self.text_styles[ts.ordinal];
<* The font of body text. *>
fn FontId Style.body_font(&self) => self.text_styles[TextStyle.BODY.ordinal];
<* Style to use for non-interactive widgets. Rust: `Style::noninteractive`. *>
fn WidgetVisuals* Style.noninteractive(&self) => &self.visuals.widgets.noninteractive;
<*
 Use this style for interactive things: the widget visuals for the response's interaction state.
 Note that you must already have a response, i.e. you must allocate space and interact BEFORE painting the
 widget! Rust: `Style::interact`.
*>
fn WidgetVisuals Style.interact(&self, Response* response) => *self.visuals.widgets.style(response);

<* Visuals for a selectable widget. Rust: `Style::interact_selectable`. *>
fn WidgetVisuals Style.interact_selectable(&self, Response* response, bool selected)
{
	WidgetVisuals v = *self.visuals.widgets.style(response);
	if (selected)
	{
		v.weak_bg_fill = self.visuals.selection.bg_fill;
		v.bg_fill = self.visuals.selection.bg_fill;
		v.fg_stroke = self.visuals.selection.stroke;
	}
	return v;
}

<* Constructors of `Spacing` (Rust: `Spacing::...`). *>
module egui::spacing;
import egui, emath, ecolor, epaint;

<* Default spacing. Rust: `Spacing::default` (values of this port's theme). *>
fn Spacing default_()
{
	return {
		.item_spacing = { 8, 3 },
		.window_margin = margin::same(6),
		.button_padding = { 4, 1 },
		.menu_margin = margin::same(6),
		.indent = 18,
		.interact_size = { 40, 18 },
		.slider_width = 100,
		.slider_rail_height = 8,
		.combo_width = 100,
		.text_edit_width = 280,
		.extra_text_line_spacing = 0,
		.icon_width = 14,
		.icon_width_inner = 8,
		.icon_spacing = 4,
		.tooltip_width = 500,
		.menu_width = 400,
		.menu_spacing = 2,
		.indent_ends_with_horizontal_line = false,
		.combo_height = 200,
		.scroll = egui::SCROLL_FLOATING,
		.default_area_size = { 600, 400 },
	};
}

<* Constructors of `Interaction` (Rust: `Interaction::...`). *>
module egui::interaction;
import egui, emath, ecolor, epaint;

<* Default interaction settings. Rust: `Interaction::default`. *>
fn Interaction default_()
{
	return {
		.interact_radius = 5,
		.resize_grab_radius_side = 3,
		.resize_grab_radius_corner = 10,
		.show_tooltips_only_when_still = true,
		.tooltip_delay = 0.5f,
		.tooltip_grace_time = 0.2f,
		.selectable_labels = true,
		.multi_widget_text_select = true,
	};
}

<* Constructors of `Style` (Rust: `Style::...`). *>
module egui::style;
import egui, emath, ecolor, epaint;

<* The default style. Rust: `Style::default`. *>
fn Style default_()
{
	return {
		.override_text_valign = CENTER,
		.has_override_text_valign = true,
		.text_styles = egui::default_text_styles(),
		.drag_value_text_style = BUTTON,
		.spacing = spacing::default_(),
		.interaction = interaction::default_(),
		.visuals = visuals::dark(),
		.animation_time = 0.2f,
		.hover_highlight = delayed_highlight::default_(),
		.debug = debug_options::default_(),
		.wrap = true,
		.explanation_tooltips = false,
		.scroll_animation = scroll_animation::default_(),
	};
}
