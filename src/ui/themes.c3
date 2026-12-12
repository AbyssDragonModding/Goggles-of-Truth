// goggles::ui::themes: the window's themes (Zig src/ui/themes.zig). The randomizer's own (Raven's glass dark look:
// frosted glass panels and widgets, with the Kokiri green accent and the night-sky wallpaper behind them, ui/wallpaper)
// and every built-in look of Raven, chosen on the General Settings tab and kept in user_settings.toml ([app] theme).
//
// What the window colours itself goes through style classes, so each theme can give them its own colours:
//   Heading      the gold card titles (Label)
//   Muted        the grey help text (Label)
//   PickerFace   a search drop-down's field (Border; ui/search_picker)
//   PickerPopup  the search drop-down's popup (Border)
// The randomizer's theme keeps the colours the window always had; Raven's looks take them from the look itself
// (its control, popup, success and danger colours), so light looks stay readable.
//
// Buttons are pills in every theme: their corner radius is half their height, and they get extra room left and
// right for the rounded ends (`apply_button_shape`).
//
// Differences from Zig: Raven's C3 bindings have no colour struct, so `Color` (Zig `r.Color`) is defined here, and
// `apply_theme` takes the wallpaper as an `Id` with `raven::INVALID_ID` for none (Zig: `?r.Texture` with null).
module goggles::ui::themes;
import raven;

struct Theme
{
	<* the value user_settings.toml keeps *>
	String value;
	ZString label;
	Look look;
	<* the randomizer's own colours, accent and wallpaper over the look *>
	bool is_randomizer_theme;
}

const String DEFAULT_VALUE = "goggles_of_truth";

const Theme[*] THEMES = {
	{ .value = DEFAULT_VALUE, .label = "Goggles of Truth (default)", .look = Look.RAVEN_GLASS_DARK, .is_randomizer_theme = true },
	{ .value = "raven_dark", .label = "Raven Dark", .look = Look.RAVEN_DARK },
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

<* The index of the theme user_settings.toml names; NOT_FOUND for an unknown name (Zig: null). *>
fn usz? index_of_theme(String value)
{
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

const float[3] KOKIRI_GREEN_ACCENT @local = { 0.36f, 0.80f, 0.56f };

// The randomizer theme's colours (the ones the window had before themes could be chosen).
const Color RANDOMIZER_HEADING @local = { 0.961f, 0.800f, 0.380f, 1.0f }; // #F5CC61
const Color RANDOMIZER_MUTED @local = { 0.780f, 0.820f, 0.859f, 0.85f }; // #C7D1DBD9
const Color RANDOMIZER_FACE_BACKGROUND @local = { 1.0f, 1.0f, 1.0f, 0.05f }; // #FFFFFF0D
const Color RANDOMIZER_OUTLINE @local = { 1.0f, 1.0f, 1.0f, 0.18f }; // #FFFFFF2E
const Color RANDOMIZER_POPUP_BACKGROUND @local = { 0.118f, 0.129f, 0.149f, 1.0f }; // #1E2126
const Color RANDOMIZER_SUCCESS @local = { 0.40f, 0.86f, 0.52f, 1.0f };
const Color RANDOMIZER_DANGER @local = { 0.96f, 0.46f, 0.44f, 1.0f };
const Color RANDOMIZER_PLACEHOLDER @local = { 0.78f, 0.82f, 0.86f, 0.6f };
// Raven's looks: the gold titles, darker on a light look so they stay readable on white
const Color HEADING_ON_DARK @local = RANDOMIZER_HEADING;
const Color HEADING_ON_LIGHT @local = { 0.545f, 0.388f, 0.0f, 1.0f }; // #8B6300

<* The colours the window's code sets itself (the game check's line, the drop-downs' text), for the theme in use. *>
struct CodeColors
{
	<* the gold of the card titles (the Checklist tab's area headings) *>
	Color heading;
	Color muted;
	Color success;
	Color danger;
	Color placeholder;
}

<* The randomizer theme's code colours: what `code_colors` gives before any theme is applied. *>
const CodeColors RANDOMIZER_CODE_COLORS = {
	.heading = RANDOMIZER_HEADING,
	.muted = RANDOMIZER_MUTED,
	.success = RANDOMIZER_SUCCESS,
	.danger = RANDOMIZER_DANGER,
	.placeholder = RANDOMIZER_PLACEHOLDER,
};

CodeColors current_code_colors @local = RANDOMIZER_CODE_COLORS;

fn CodeColors code_colors() => current_code_colors;

<*
 Makes `theme` the window's theme: its look, then the window's styles over it (a look change drops every style and
 theme colour, so all of them are set again each time). `wallpaper` is the randomizer theme's background
 (`raven::INVALID_ID` for none).
*>
fn void apply_theme(Theme theme, Id wallpaper)
{
	raven::look_set(theme.look);
	if (theme.is_randomizer_theme)
	{
		raven::theme_set_accent(KOKIRI_GREEN_ACCENT[0], KOKIRI_GREEN_ACCENT[1], KOKIRI_GREEN_ACCENT[2]);
		raven::theme_set_wallpaper(wallpaper);
		set_class_color("Label", "Heading", ColorRole.TEXT, RANDOMIZER_HEADING);
		set_class_color("Label", "Muted", ColorRole.TEXT, RANDOMIZER_MUTED);
		set_class_color("Border", "PickerFace", ColorRole.PANEL, RANDOMIZER_FACE_BACKGROUND);
		set_class_color("Border", "PickerFace", ColorRole.BORDER, RANDOMIZER_OUTLINE);
		set_class_color("Border", "PickerPopup", ColorRole.PANEL, RANDOMIZER_POPUP_BACKGROUND);
		set_class_color("Border", "PickerPopup", ColorRole.BORDER, RANDOMIZER_OUTLINE);
		current_code_colors = RANDOMIZER_CODE_COLORS;
	}
	else
	{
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
		current_code_colors = {
			.heading = dark ? HEADING_ON_DARK : HEADING_ON_LIGHT,
			.muted = muted,
			.success = theme_color(ColorRole.SUCCESS),
			.danger = theme_color(ColorRole.DANGER),
			.placeholder = theme_color(ColorRole.TEXT_PLACEHOLDER),
		};
	}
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
