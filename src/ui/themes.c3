// goggles::ui::themes: the window's themes (Zig src/ui/themes.zig): every built-in look of Raven, chosen on the
// General Settings tab and kept in user_settings.toml ([app] theme). Raven Dark is the default.
//
// Deprecated since 0.9.0: the randomizer's own "Goggles of Truth" theme (Raven's glass dark look with a green accent
// and a night-sky wallpaper, src/ui/wallpaper.c3). It is no longer offered; a user_settings.toml that still names it
// ("goggles_of_truth") gets the default, Raven Dark, without a message, and the window saves Raven Dark from then on.
//
// What the window colours itself goes through style classes, so each theme can give them its own colours:
//   Heading      the gold card titles (Label)
//   Muted        the grey help text (Label)
//   PickerFace   a search drop-down's field (Border; ui/search_picker)
//   PickerPopup  the search drop-down's popup (Border)
//   Card         the cards every page is made of (Border): a thin outline over the look's own panel, so the cards
//                stand out from the page in light and dark looks alike
//   TabButton    a tab (Border; src/ui/tab_bar.c3): no background, faded text...
//   TabButtonHover   ...the one under the mouse: the look's hover colour...
//   TabButtonActive  ...the open one: the look's tab bar colour, full text
//   SegmentPlain, SegmentPrimary  the title bar's joined buttons (Border; src/ui/segment_button.c3), in the look's
//                button and accent colours, each also ...Hover, ...Pressed and ...Disabled
//   SegmentDivider  the line between two of them
//   TabRule      the line under the window's tabs (Border), in that colour too: the open tab stands on it, and the
//                Randomizer and Debug tabs hang from it
// They take their colours from the look itself (its control, popup, success and danger colours), so light looks stay
// readable.
//
// Buttons are pills in every theme: their corner radius is half their height, and they get extra room left and
// right for the rounded ends (`apply_button_shape`).
//
// Differences from Zig: Raven's C3 bindings have no colour struct, so `Color` (Zig `r.Color`) is defined here.
module goggles::ui::themes;
import raven;

struct Theme
{
	<* the value user_settings.toml keeps *>
	String value;
	ZString label;
	Look look;
}

const String DEFAULT_VALUE = "raven_dark";
<* The deprecated Goggles of Truth theme's value: a saved one gets the default theme. *>
const String DEPRECATED_GOGGLES_OF_TRUTH_VALUE = "goggles_of_truth";

const Theme[*] THEMES = {
	{ .value = DEFAULT_VALUE, .label = "Raven Dark", .look = Look.RAVEN_DARK },
	{ .value = "raven_light", .label = "Raven Light", .look = Look.RAVEN_LIGHT },
	{ .value = "raven_glass_dark", .label = "Raven Glass Dark", .look = Look.RAVEN_GLASS_DARK },
	{ .value = "raven_glass_light", .label = "Raven Glass Light", .look = Look.RAVEN_GLASS_LIGHT },
	{ .value = "raven_high_contrast_dark", .label = "High Contrast Dark", .look = Look.RAVEN_HIGH_CONTRAST_DARK },
	{ .value = "raven_high_contrast_light", .label = "High Contrast Light", .look = Look.RAVEN_HIGH_CONTRAST_LIGHT },
	{ .value = "windows_dark", .label = "Windows Dark", .look = Look.WINDOWS_DARK },
	{ .value = "windows_light", .label = "Windows Light", .look = Look.WINDOWS_LIGHT },
	{ .value = "macos_dark", .label = "macOS Dark", .look = Look.MACOS_DARK },
	{ .value = "macos_light", .label = "macOS Light", .look = Look.MACOS_LIGHT },
	{ .value = "macos_glass_dark", .label = "macOS Glass Dark", .look = Look.MACOS_GLASS_DARK },
	{ .value = "macos_glass_light", .label = "macOS Glass Light", .look = Look.MACOS_GLASS_LIGHT },
	{ .value = "gnome_dark", .label = "GNOME Dark", .look = Look.GNOME_DARK },
	{ .value = "gnome_light", .label = "GNOME Light", .look = Look.GNOME_LIGHT },
	{ .value = "native_dark", .label = "This System's Look, Dark", .look = Look.NATIVE_DARK },
	{ .value = "native_light", .label = "This System's Look, Light", .look = Look.NATIVE_LIGHT },
};

<* The picker's rows, index for index with `THEMES` (Zig: `theme_labels`, built at compile time the same way). *>
const ZString[THEMES.len] THEME_LABELS = @labels_of_themes();
<* The values user_settings.toml keeps, index for index with `THEMES` (Zig: `theme_values`). *>
const String[THEMES.len] THEME_VALUES = @values_of_themes();

macro @labels_of_themes() @local
{
	var $labels = (ZString[]){};
	$for var $i = 0; $i < THEMES.len; $i++:
		$labels = $labels +++ THEMES[$i].label;
	$endfor
	return $labels;
}

macro @values_of_themes() @local
{
	var $values = (String[]){};
	$for var $i = 0; $i < THEMES.len; $i++:
		$values = $values +++ THEMES[$i].value;
	$endfor
	return $values;
}

<*
 The index of the theme user_settings.toml names; NOT_FOUND for an unknown name (Zig: null). The deprecated Goggles of
 Truth theme is the default one's.
*>
fn usz? index_of_theme(String value)
{
	if (value == DEPRECATED_GOGGLES_OF_TRUTH_VALUE) value = DEFAULT_VALUE;
	foreach (index, theme : THEMES)
	{
		if (theme.value == value) return (usz)index;
	}
	return NOT_FOUND~;
}

<* A colour, red, green, blue and alpha from 0 to 1 (Zig: `raven.Color`). *>
struct Color
{
	float r;
	float g;
	float b;
	float a;
}

fn Color rgba(float r, float g, float b, float a) => { r, g, b, a };

// The gold of the card titles, darker on a light look so they stay readable on white
const Color HEADING_ON_DARK @local = { 0.961f, 0.800f, 0.380f, 1.0f }; // #F5CC61
const Color HEADING_ON_LIGHT @local = { 0.545f, 0.388f, 0.0f, 1.0f }; // #8B6300
<* the Checklist tab's shop shelves seen and not bought yet: orange (the in-game overlay's too) *>
const Color SEEN_ON_DARK @local = { 1.0f, 0.651f, 0.302f, 1.0f }; // #FFA64D
const Color SEEN_ON_LIGHT @local = { 0.604f, 0.290f, 0.0f, 1.0f }; // #9A4A00

<* The colours the window's code sets itself (the game check's line, the drop-downs' text), for the theme in use. *>
struct CodeColors
{
	<* the gold of the card titles (the Checklist tab's area headings) *>
	Color heading;
	Color muted;
	Color success;
	<* a shop shelf seen and not bought yet (the Checklist tab) *>
	Color seen;
	Color danger;
	Color placeholder;
}

<*
 What `code_colors` gives before any theme is applied (the deprecated Goggles of Truth theme's colours, as in Zig);
 `apply_theme` replaces them at once.
*>
const CodeColors STARTING_CODE_COLORS = {
	.heading = HEADING_ON_DARK,
	.muted = { 0.780f, 0.820f, 0.859f, 0.85f }, // #C7D1DBD9
	.success = { 0.40f, 0.86f, 0.52f, 1.0f },
	.seen = SEEN_ON_DARK,
	.danger = { 0.96f, 0.46f, 0.44f, 1.0f },
	.placeholder = { 0.78f, 0.82f, 0.86f, 0.6f },
};

CodeColors current_code_colors @local = STARTING_CODE_COLORS;

fn CodeColors code_colors() => current_code_colors;

<*
 Makes `theme` the window's theme: its look, then the window's styles over it (a look change drops every style and
 theme colour, so all of them are set again each time).
*>
fn void apply_theme(Theme theme)
{
	raven::look_set(theme.look);
	raven::theme_set_wallpaper(raven::INVALID_ID);
	bool dark = raven::theme_is_dark() != 0;
	Color text = theme_color(ColorRole.TEXT);
	// help text: the look's text colour, a little faded
	Color muted = rgba(text.r, text.g, text.b, 0.72f);
	set_class_color("Label", "Heading", ColorRole.TEXT, dark ? HEADING_ON_DARK : HEADING_ON_LIGHT);
	set_class_color("Label", "Muted", ColorRole.TEXT, muted);
	set_class_color("Border", "PickerFace", ColorRole.PANEL, theme_color(ColorRole.CONTROL));
	set_class_color("Border", "PickerFace", ColorRole.BORDER, theme_color(ColorRole.CONTROL_BORDER));
	set_class_color("Border", "PickerPopup", ColorRole.PANEL, theme_color(ColorRole.POPUP));
	set_class_color("Border", "PickerPopup", ColorRole.BORDER, theme_color(ColorRole.POPUP_BORDER));
	set_class_color("Border", "Card", ColorRole.BORDER, theme_color(ColorRole.SEPARATOR));
	Color tab_color = theme_color(ColorRole.HEADER);
	set_class_color("Border", "TabButton", ColorRole.PANEL, rgba(0, 0, 0, 0));
	set_class_color("Border", "TabButton", ColorRole.TEXT, muted);
	set_class_color("Border", "TabButtonHover", ColorRole.PANEL, theme_color(ColorRole.CONTROL_HOVERED));
	set_class_color("Border", "TabButtonHover", ColorRole.TEXT, text);
	set_class_color("Border", "TabButtonActive", ColorRole.PANEL, tab_color);
	set_class_color("Border", "TabButtonActive", ColorRole.TEXT, text);
	set_class_color("Border", "TabRule", ColorRole.PANEL, tab_color);
	apply_segment_button_colors(text);
	current_code_colors = {
		.heading = dark ? HEADING_ON_DARK : HEADING_ON_LIGHT,
		.muted = muted,
		.success = theme_color(ColorRole.SUCCESS),
		.seen = dark ? SEEN_ON_DARK : SEEN_ON_LIGHT,
		.danger = theme_color(ColorRole.DANGER),
		.placeholder = theme_color(ColorRole.TEXT_PLACEHOLDER),
	};
	apply_button_shape();
}

<* The current theme's colour for `role` (Zig: `r.themeGetColor`). *>
fn Color theme_color(ColorRole role) @local
{
	Color color = { 0, 0, 0, 1 };
	raven::theme_get_color(role, &color.r, &color.g, &color.b, &color.a);
	return color;
}

fn void set_class_color(ZString widget, ZString style_class, ColorRole role, Color color) @local
{
	raven::theme_set_style_color(widget, style_class, role, color.r, color.g, color.b, color.a);
}

<* The colours of the title bar's joined buttons (src/ui/segment_button.c3), from the look's own button colours. *>
fn void apply_segment_button_colors(Color text) @local
{
	Color accent = theme_color(ColorRole.ACCENT);
	Color accent_hovered = theme_color(ColorRole.ACCENT_HOVERED);
	Color accent_text = theme_color(ColorRole.ACCENT_TEXT);
	Color disabled_text = theme_color(ColorRole.TEXT_DISABLED);
	SegmentColors[*] looks = {
		{ "SegmentPlain", theme_color(ColorRole.CONTROL), text },
		{ "SegmentPlainHover", theme_color(ColorRole.CONTROL_HOVERED), text },
		{ "SegmentPlainPressed", theme_color(ColorRole.CONTROL_PRESSED), text },
		{ "SegmentPlainDisabled", theme_color(ColorRole.CONTROL), disabled_text },
		{ "SegmentPrimary", accent, accent_text },
		{ "SegmentPrimaryHover", accent_hovered, accent_text },
		{ "SegmentPrimaryPressed", shaded(accent_hovered, 0.85f), accent_text },
		{ "SegmentPrimaryDisabled", theme_color(ColorRole.CONTROL), disabled_text },
	};
	foreach (look : looks)
	{
		set_class_color("Border", look.style_class, ColorRole.PANEL, look.fill);
		set_class_color("Border", look.style_class, ColorRole.TEXT, look.text);
	}
	set_class_color("Border", "SegmentDivider", ColorRole.PANEL, theme_color(ColorRole.SEPARATOR));
}

<* `color` with its red, green and blue times `factor` (below 1: darker). *>
fn Color shaded(Color color, float factor) @local => { color.r * factor, color.g * factor, color.b * factor, color.a };

struct SegmentColors @local
{
	ZString style_class;
	Color fill;
	Color text;
}

<*
 Pill buttons: the corner radius is half the button height (the look's control height: no button in the window sets
 a height of its own), and the padding left and right grows by a quarter of the height, so a button wider than it is
 tall has room for its rounded ends.
*>
fn void apply_button_shape() @local
{
	float button_height = raven::theme_get_metric(Metric.CONTROL_HEIGHT);
	float look_padding_x = raven::theme_get_metric(Metric.PADDING_X);
	raven::theme_set_style_metric("Button", "", Metric.CORNER_RADIUS, button_height / 2.0f);
	raven::theme_set_style_metric("Button", "", Metric.PADDING_X, look_padding_x + button_height / 4.0f);
}
