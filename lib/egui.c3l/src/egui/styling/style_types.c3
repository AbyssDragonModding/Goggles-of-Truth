<*
 The widget styling framework: value types (a C3 extension; Rust egui has no stylesheets).

 A `StyleSheet` holds CSS-like rules (`button.primary:hover { background: ...; }`). Each rule's `StyleProps`
 is cascaded by specificity and source order, inherited properties flow down the `Ui` tree, and the result is
 laid over egui's own `WidgetVisuals` (the fallback base layer) to give a `WidgetLook`: what a widget paints.
 With no stylesheet installed (`Context.set_style_sheet(null)`, the default) none of this runs and egui paints
 exactly as before.

 This file has the property values: widget kinds, states, fills and gradients, shadows, easing curves, the
 property set `StyleProps` and the animatable `LookValues`.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

// ---------------------------------------------------------------------------
// Widget kinds and states

<*
 What a selector's type part names: a kind of widget, or a kind of container (`Ui`). The text form is the
 `css` name (`button`, `text_edit`, ...; `-` and `_` are interchangeable when parsing).
*>
enum WidgetKind : char (String css)
{
	<* `*`: anything. *>
	ANY { "*" },
	<* `ui`: any `Ui` (only meaningful as an ancestor, e.g. `ui.toolbar > button`). *>
	UI { "ui" },
	<* `Button` (and `ui.button`, image buttons, menu buttons). *>
	BUTTON { "button" },
	<* A selectable `Button` (`button::selectable`, `ui.selectable_label`, `ui.selectable_value`). *>
	SELECTABLE { "selectable" },
	<* `Checkbox`. *>
	CHECKBOX { "checkbox" },
	<* `RadioButton`. *>
	RADIO { "radio" },
	<* The toggle switch (`toggle_ui`, `toggle`). *>
	TOGGLE { "toggle" },
	<* `Label`. *>
	LABEL { "label" },
	<* `Hyperlink` and `Link`. *>
	HYPERLINK { "hyperlink" },
	<* `Slider` (the rail is the background, the handle uses `accent-color`). *>
	SLIDER { "slider" },
	<* `DragValue`. *>
	DRAG_VALUE { "drag_value" },
	<* `TextEdit`. *>
	TEXT_EDIT { "text_edit" },
	<* The button of a `ComboBox`. *>
	COMBO_BOX { "combo_box" },
	<* The header of a `CollapsingHeader`. *>
	COLLAPSING { "collapsing" },
	<* `ProgressBar` (the bar uses `accent-color`). *>
	PROGRESS_BAR { "progress_bar" },
	<* `Separator` (`border-top-color` / `border-top-width` are the line). *>
	SEPARATOR { "separator" },
	<* The scroll bars of a `ScrollArea` (the track is the background, the handle uses `accent-color`). *>
	SCROLL_BAR { "scroll_bar" },
	<* A `Frame` (e.g. `ui.group`, `frame::group`). *>
	FRAME { "frame" },
	<* A `Window`. *>
	WINDOW { "window" },
	<* A side or top/bottom panel; `panel` also matches the central panel. *>
	PANEL { "panel" },
	<* The `CentralPanel`. *>
	CENTRAL_PANEL { "central_panel" },
	<* A menu. *>
	MENU { "menu" },
	<* A popup (and pickers). *>
	POPUP { "popup" },
	<* A tooltip. *>
	TOOLTIP { "tooltip" },
	<* A `Modal`. *>
	MODAL { "modal" },
	<* A `ScrollArea` (only as an ancestor). *>
	SCROLL_AREA { "scroll_area" },
}

<* The widget kind a `Ui` of this `UiKind` is matched as (containers; everything else is `UI`). *>
fn WidgetKind UiKind.widget_kind(self)
{
	switch (self)
	{
		case WINDOW: return WidgetKind.WINDOW;
		case CENTRAL_PANEL: return WidgetKind.CENTRAL_PANEL;
		case LEFT_PANEL:
		case RIGHT_PANEL:
		case TOP_PANEL:
		case BOTTOM_PANEL: return WidgetKind.PANEL;
		case MODAL: return WidgetKind.MODAL;
		case FRAME: return WidgetKind.FRAME;
		case SCROLL_AREA: return WidgetKind.SCROLL_AREA;
		case MENU: return WidgetKind.MENU;
		case POPUP:
		case PICKER: return WidgetKind.POPUP;
		case TOOLTIP: return WidgetKind.TOOLTIP;
		case COLLAPSIBLE: return WidgetKind.COLLAPSING;
		default: return WidgetKind.UI;
	}
}

<* Does a selector naming `self` match something of kind `actual`? (`*` matches all, `panel` also the central panel.) *>
fn bool WidgetKind.matches(self, WidgetKind actual)
{
	if (self == ANY || self == actual) return true;
	if (self == PANEL && actual == CENTRAL_PANEL) return true;
	return false;
}

<* The widget kind named `name` (`button`, `text-edit`, ...). @return? STYLE_UNKNOWN_SELECTOR *>
fn WidgetKind? widget_kind_from_css(String name)
{
	foreach (k : WidgetKind::values)
	{
		if (css_ident_eq(k.css, name)) return k;
	}
	return STYLE_UNKNOWN_SELECTOR~;
}

<* Compare two identifiers, treating `-` and `_` as the same character. *>
fn bool css_ident_eq(String a, String b)
{
	if (a.len != b.len) return false;
	foreach (i, c : a)
	{
		char d = b[i];
		if (c == '-') c = '_';
		if (d == '-') d = '_';
		if (c != d) return false;
	}
	return true;
}

<*
 The states a widget is in, as matched by pseudo-classes (`:hover`, `:active`, ...). A selector matches when
 every state it names is set. `inactive` is derived: none of hovered, active, focused or disabled.
*>
bitstruct StyleStates : char
{
	<* `:hover`: the pointer is over the widget. *>
	bool hovered : 0;
	<* `:active` / `:pressed`: being pressed or dragged. *>
	bool active : 1;
	<* `:focus`: has keyboard focus. *>
	bool focused : 2;
	<* `:disabled`: not enabled. *>
	bool disabled : 3;
	<* `:selected` / `:checked` / `:on`: selected, checked or switched on. *>
	bool selected : 4;
	<* `:open`: an open combo box, menu button or collapsing header. *>
	bool open : 5;
	<* `:inactive`: none of hovered, active, focused, disabled. *>
	bool inactive : 6;
}

<* Every state in `self` is also in `actual`. *>
fn bool StyleStates.subset_of(self, StyleStates actual) => ((char)self & (char)actual) == (char)self;
<* The union of two state sets. *>
fn StyleStates StyleStates.union_(self, StyleStates other) => (StyleStates)(char)((char)self | (char)other);
<* The number of states set (for specificity). *>
fn int StyleStates.count(self)
{
	int n;
	for (char b = (char)self; b; b >>= 1) n += b & 1;
	return n;
}
<* With `inactive` recomputed from the other states. *>
fn StyleStates StyleStates.with_inactive(self)
{
	self.inactive = !self.hovered && !self.active && !self.focused && !self.disabled;
	return self;
}

<* The names of the pseudo-classes, in bit order, as written by `StyleSheet.to_text`. *>
const String[7] STYLE_STATE_NAMES = { "hover", "active", "focus", "disabled", "selected", "open", "inactive" };

<* The state named by pseudo-class `name` (`hover`, `pressed`, `checked`, ...). @return? STYLE_UNKNOWN_SELECTOR *>
fn StyleStates? style_state_from_css(String name)
{
	StyleStates s;
	switch (name)
	{
		case "hover":
		case "hovered": s.hovered = true;
		case "active":
		case "pressed": s.active = true;
		case "focus":
		case "focused": s.focused = true;
		case "disabled": s.disabled = true;
		case "selected":
		case "checked":
		case "on": s.selected = true;
		case "open": s.open = true;
		case "inactive": s.inactive = true;
		default: return STYLE_UNKNOWN_SELECTOR~;
	}
	return s;
}

<* The interaction states of a response: hovered, active (pressed / dragged), focused and disabled. *>
fn StyleStates Response.style_states(&self)
{
	StyleStates s;
	s.hovered = self.hovered() || self.highlighted();
	s.active = self.is_pointer_button_down_on() || self.dragged();
	s.focused = self.has_focus();
	s.disabled = !self.enabled;
	return s.with_inactive();
}

// ---------------------------------------------------------------------------
// Faults

<* A stylesheet text has a syntax error (see `StyleParseError` for where). *>
excuse STYLE_SYNTAX_ERROR;
<* A declaration names a property that does not exist. *>
excuse STYLE_UNKNOWN_PROPERTY;
<* A property value could not be parsed. *>
excuse STYLE_BAD_VALUE;
<* A selector names an unknown widget kind or pseudo-class. *>
excuse STYLE_UNKNOWN_SELECTOR;
<* A `$variable` is used before it is declared. *>
excuse STYLE_UNKNOWN_VARIABLE;
<* A selector has too many parts or classes, or a value too many stops or shadows. *>
excuse STYLE_TOO_MANY;

// ---------------------------------------------------------------------------
// Fills and gradients

<* What a fill paints. *>
enum StyleFillKind : char
{
	<* Nothing (transparent). *>
	NONE,
	<* One color: `stops[0].color`. *>
	SOLID,
	<* `linear-gradient(angle, stops...)`. *>
	LINEAR,
	<* `radial-gradient(stops...)`, an ellipse reaching the farthest corner. *>
	RADIAL,
}

<* Most color stops of a gradient. *>
const STYLE_MAX_STOPS = 8;
<* Most shadows of a `box-shadow`. *>
const STYLE_MAX_SHADOWS = 4;

<* A gradient color stop: `color` at `pos` (0 = start of the gradient line, 1 = end). *>
struct GradientStop
{
	float pos;
	Color32 color;
}

<*
 A background fill: nothing, a solid color, or a linear or radial gradient.

 A linear gradient's `angle` follows CSS: 0 degrees runs bottom to top, 90 degrees left to right; the
 gradient line is as long as the box's projection onto it, so the first and last stops land on the corners.
 A radial gradient is an ellipse centered at `center` (0..1 in the box) reaching the farthest corner.
*>
struct StyleFill
{
	StyleFillKind kind;
	char stop_count;      // used entries of `stops` (1 for SOLID)
	float angle;          // LINEAR: degrees
	Vec2 center;          // RADIAL: center, 0..1 within the box
	GradientStop[STYLE_MAX_STOPS] stops;
}

<* Is anything painted? *>
fn bool StyleFill.is_visible(&self)
{
	if (self.kind == NONE) return false;
	foreach (s : self.stops[:self.stop_count]) if (s.color[3] != 0 || s.color.rgb != (char[<3>]){ 0, 0, 0 }) return true;
	return false;
}

<* Is it a gradient (needs a mesh)? *>
fn bool StyleFill.is_gradient(&self) => self.kind == LINEAR || self.kind == RADIAL;

<* The color at gradient position `t` (stops interpolated in gamma space, premultiplied; clamped at the ends). *>
fn Color32 StyleFill.color_at(&self, float t)
{
	switch (self.kind)
	{
		case NONE: return color32::TRANSPARENT;
		case SOLID: return self.stops[0].color;
		default: break;
	}
	usz n = self.stop_count;
	if (n == 0) return color32::TRANSPARENT;
	if (t <= self.stops[0].pos) return self.stops[0].color;
	for (usz i = 1; i < n; i++)
	{
		GradientStop a = self.stops[i - 1];
		GradientStop b = self.stops[i];
		if (t <= b.pos)
		{
			float span = b.pos - a.pos;
			float f = span > 0 ? (t - a.pos) / span : 1.0f;
			return lerp_color32(a.color, b.color, f);
		}
	}
	return self.stops[n - 1].color;
}

<* One representative color: the solid color, or the color in the middle of a gradient. *>
fn Color32 StyleFill.average_color(&self)
{
	if (self.kind == SOLID) return self.stops[0].color;
	if (self.kind == NONE) return color32::TRANSPARENT;
	return self.color_at(0.5f);
}

<* The unit direction of a linear gradient of `angle_deg` degrees (CSS: 0 = up, 90 = right; y grows downwards). *>
fn Vec2 gradient_direction(float angle_deg)
{
	float a = angle_deg * (float)math::PI / 180.0f;
	return { math::sin(a), -math::cos(a) };
}

<*
 The gradient position (0 at the start, 1 at the end) of point `p` for this fill painted over `rect`.
 For SOLID / NONE it is 0.
*>
fn float StyleFill.t_at(&self, Rect rect, Pos2 p)
{
	switch (self.kind)
	{
		case LINEAR:
			Vec2 d = gradient_direction(self.angle);
			Vec2 half = rect.size() * 0.5f;
			float half_len = math::abs(half.x * d.x) + math::abs(half.y * d.y);
			if (half_len <= 0) return 0.0f;
			return ((p - rect.center()).dot(d) / half_len + 1.0f) * 0.5f;
		case RADIAL:
			Pos2 c = rect.min + rect.size() * self.center;
			Vec2 r = { math::max(c.x - rect.min.x, rect.max.x - c.x), math::max(c.y - rect.min.y, rect.max.y - c.y) };
			r *= (float)math::SQRT2;
			if (r.x <= 0 || r.y <= 0) return 0.0f;
			return ((p - c) / r).length();
		default:
			return 0.0f;
	}
}

<* The fill with every color multiplied by `opacity` (premultiplied: all channels scale). *>
fn StyleFill StyleFill.multiply_opacity(self, float opacity)
{
	if (opacity >= 1.0f) return self;
	foreach (&s : self.stops[:self.stop_count]) s.color = s.color.gamma_multiply(math::max(opacity, 0.0f));
	return self;
}

<*
 Interpolate between two fills. Fills of the same shape interpolate stop by stop; otherwise `self` is first
 re-sampled into the shape of `to` (a solid color becomes a gradient of that one color), so solid colors and
 gradients blend smoothly into each other.
*>
fn StyleFill StyleFill.lerp(self, StyleFill to, float t)
{
	if (t <= 0.0f) return self;
	if (t >= 1.0f) return to;
	if (self.kind == NONE) self = style_fill::solid(color32::TRANSPARENT);
	if (to.kind == NONE) to = style_fill::solid(color32::TRANSPARENT);
	if (self.kind != to.kind || self.stop_count != to.stop_count)
	{
		if (to.kind == SOLID && self.is_gradient())
		{
			// Blend into a solid color: keep the gradient's shape, fade its stops to the color.
			StyleFill r = self;
			foreach (&s : r.stops[:r.stop_count]) s.color = lerp_color32(s.color, to.stops[0].color, t);
			return r;
		}
		StyleFill from = to;
		for (usz i = 0; i < from.stop_count; i++)
		{
			from.stops[i].color = self.kind == SOLID ? self.stops[0].color : self.color_at(to.stops[i].pos);
		}
		self = from;
	}
	StyleFill r = to;
	r.angle = emath::lerp(self.angle, to.angle, t);
	r.center = self.center + (to.center - self.center) * t;
	for (usz i = 0; i < r.stop_count; i++)
	{
		r.stops[i].pos = emath::lerp(self.stops[i].pos, to.stops[i].pos, t);
		r.stops[i].color = lerp_color32(self.stops[i].color, to.stops[i].color, t);
	}
	return r;
}

<* Same kind, stops and geometry. *>
fn bool StyleFill.eq(&self, StyleFill* o)
{
	if (self.kind != o.kind || self.stop_count != o.stop_count) return false;
	if (self.kind == LINEAR && self.angle != o.angle) return false;
	if (self.kind == RADIAL && self.center != o.center) return false;
	for (usz i = 0; i < self.stop_count; i++)
	{
		if (self.stops[i].pos != o.stops[i].pos || self.stops[i].color != o.stops[i].color) return false;
	}
	return true;
}

<* Linear interpolation of two colors, channel by channel in gamma space (as CSS gradients do). *>
fn Color32 lerp_color32(Color32 a, Color32 b, float t)
{
	if (t <= 0.0f) return a;
	if (t >= 1.0f) return b;
	float[<4>] fa = (float[<4>])a;
	float[<4>] fb = (float[<4>])b;
	float[<4>] r = fa + (fb - fa) * t + 0.5f;
	r = math::clamp(r, (float[<4>]){ 0, 0, 0, 0 }, (float[<4>]){ 255, 255, 255, 255 });
	return (Color32)r;
}

<* Constructors of `StyleFill`. *>
module egui::style_fill;
import egui, emath, ecolor, epaint;

<* No fill. *>
const StyleFill NONE = {};
<* A solid color. *>
fn StyleFill solid(Color32 color) => { .kind = SOLID, .stop_count = 1, .stops = { [0] = { 0, color } } };
<* A two-color linear gradient at `angle` degrees (CSS convention). *>
fn StyleFill linear(float angle, Color32 from, Color32 to)
	=> { .kind = LINEAR, .stop_count = 2, .angle = angle, .stops = { [0] = { 0, from }, [1] = { 1, to } } };
<* A two-color radial gradient from the center outwards. *>
fn StyleFill radial(Color32 inner, Color32 outer)
	=> { .kind = RADIAL, .stop_count = 2, .center = { 0.5f, 0.5f }, .stops = { [0] = { 0, inner }, [1] = { 1, outer } } };

module egui;
import emath, ecolor, epaint, std::math @norecurse;

// ---------------------------------------------------------------------------
// Shadows

<*
 One `box-shadow`: `offset`, `blur` and `spread` in points; `inset` shadows are painted inside the box
 (along its edges), outer ones behind it.
*>
struct BoxShadow
{
	Vec2 offset;
	float blur;
	float spread;
	Color32 color;
	bool inset;
}

<* Interpolate two shadows. *>
fn BoxShadow BoxShadow.lerp(self, BoxShadow to, float t)
{
	return {
		self.offset + (to.offset - self.offset) * t,
		emath::lerp(self.blur, to.blur, t),
		emath::lerp(self.spread, to.spread, t),
		lerp_color32(self.color, to.color, t),
		t < 0.5f ? self.inset : to.inset,
	};
}

<* Same shadow. *>
fn bool BoxShadow.eq(self, BoxShadow o) => self.offset == o.offset && self.blur == o.blur && self.spread == o.spread && self.color == o.color && self.inset == o.inset;

// ---------------------------------------------------------------------------
// Easing

<* A transition timing function (CSS `transition-timing-function`). *>
enum StyleEasingKind : char (String css)
{
	LINEAR { "linear" },
	EASE { "ease" },
	EASE_IN { "ease-in" },
	EASE_OUT { "ease-out" },
	EASE_IN_OUT { "ease-in-out" },
	CUBIC_BEZIER { "cubic-bezier" },
}

<* An easing curve: a CSS keyword or `cubic-bezier(x1, y1, x2, y2)` (the keywords are cubic béziers too). *>
struct StyleEasing
{
	StyleEasingKind kind;
	float[<4>] bezier;  // x1 y1 x2 y2, for CUBIC_BEZIER
}

<* The control points of the curve. *>
fn float[<4>] StyleEasing.control_points(&self)
{
	switch (self.kind)
	{
		case LINEAR: return { 0, 0, 1, 1 };
		case EASE: return { 0.25f, 0.1f, 0.25f, 1.0f };
		case EASE_IN: return { 0.42f, 0, 1, 1 };
		case EASE_OUT: return { 0, 0, 0.58f, 1 };
		case EASE_IN_OUT: return { 0.42f, 0, 0.58f, 1 };
		case CUBIC_BEZIER: return self.bezier;
	}
}

<* Map progress `t` (0..1) through the curve. *>
fn float StyleEasing.apply(&self, float t)
{
	t = math::clamp(t, 0.0f, 1.0f);
	if (self.kind == LINEAR) return t;
	return cubic_bezier_ease(self.control_points(), t);
}

<* Evaluate the CSS cubic bézier `p` (x1 y1 x2 y2) at x = `x`: solve x(s) = x by Newton steps with a bisection fallback, return y(s). *>
fn float cubic_bezier_ease(float[<4>] p, float x)
{
	if (x <= 0.0f) return 0.0f;
	if (x >= 1.0f) return 1.0f;
	float s = x;
	for (int i = 0; i < 8; i++)
	{
		float err = bezier_coord(p.x, p.z, s) - x;
		if (math::abs(err) < 1e-5f) return bezier_coord(p.y, p.w, s);
		float d = bezier_slope(p.x, p.z, s);
		if (math::abs(d) < 1e-6f) break;
		s -= err / d;
	}
	float lo = 0.0f;
	float hi = 1.0f;
	s = x;
	for (int i = 0; i < 40; i++)
	{
		float v = bezier_coord(p.x, p.z, s);
		if (math::abs(v - x) < 1e-6f) break;
		if (v < x)
		{
			lo = s;
		}
		else
		{
			hi = s;
		}
		s = (lo + hi) * 0.5f;
	}
	return bezier_coord(p.y, p.w, s);
}

<* One coordinate of a cubic bézier from (0,0) to (1,1) with control coordinates `a`, `b`. *>
fn float bezier_coord(float a, float b, float s) @private
{
	float u = 1.0f - s;
	return 3.0f * u * u * s * a + 3.0f * u * s * s * b + s * s * s;
}

<* d/ds of `bezier_coord`. *>
fn float bezier_slope(float a, float b, float s) @private
{
	float u = 1.0f - s;
	return 3.0f * u * u * a + 6.0f * u * s * (b - a) + 3.0f * s * s * (1.0f - b);
}

// ---------------------------------------------------------------------------
// Properties

<*
 Every longhand property of the framework. The text name is `css`; `inherited` properties (text, font,
 cursor) flow from a styled `Ui` down to the widgets in it unless they set their own.

 Box sides are in CSS order (top, right, bottom, left); corners too (top-left, top-right, bottom-right,
 bottom-left). Shorthands (`border`, `border-radius`, `padding`, `margin`, `outline`, `transition`,
 `border-color`, ...) are parsed into these.
*>
enum StyleProp : char (String css, bool inherited)
{
	BACKGROUND { "background", false },
	BORDER_TOP_WIDTH { "border-top-width", false },
	BORDER_RIGHT_WIDTH { "border-right-width", false },
	BORDER_BOTTOM_WIDTH { "border-bottom-width", false },
	BORDER_LEFT_WIDTH { "border-left-width", false },
	BORDER_TOP_COLOR { "border-top-color", false },
	BORDER_RIGHT_COLOR { "border-right-color", false },
	BORDER_BOTTOM_COLOR { "border-bottom-color", false },
	BORDER_LEFT_COLOR { "border-left-color", false },
	RADIUS_TOP_LEFT { "border-top-left-radius", false },
	RADIUS_TOP_RIGHT { "border-top-right-radius", false },
	RADIUS_BOTTOM_RIGHT { "border-bottom-right-radius", false },
	RADIUS_BOTTOM_LEFT { "border-bottom-left-radius", false },
	BOX_SHADOW { "box-shadow", false },
	PADDING_TOP { "padding-top", false },
	PADDING_RIGHT { "padding-right", false },
	PADDING_BOTTOM { "padding-bottom", false },
	PADDING_LEFT { "padding-left", false },
	MARGIN_TOP { "margin-top", false },
	MARGIN_RIGHT { "margin-right", false },
	MARGIN_BOTTOM { "margin-bottom", false },
	MARGIN_LEFT { "margin-left", false },
	WIDTH { "width", false },
	HEIGHT { "height", false },
	MIN_WIDTH { "min-width", false },
	MIN_HEIGHT { "min-height", false },
	MAX_WIDTH { "max-width", false },
	MAX_HEIGHT { "max-height", false },
	COLOR { "color", true },
	ACCENT_COLOR { "accent-color", true },
	STROKE_WIDTH { "stroke-width", false },
	FONT_SIZE { "font-size", true },
	FONT_FAMILY { "font-family", true },
	FONT_WEIGHT { "font-weight", true },
	LETTER_SPACING { "letter-spacing", true },
	TEXT_ALIGN { "text-align", true },
	OPACITY { "opacity", false },
	EXPANSION { "expansion", false },
	BACKGROUND_IMAGE { "background-image", false },
	BACKGROUND_SLICE { "background-slice", false },
	BACKGROUND_TINT { "background-tint", false },
	CURSOR { "cursor", true },
	OUTLINE_WIDTH { "outline-width", false },
	OUTLINE_COLOR { "outline-color", false },
	OUTLINE_OFFSET { "outline-offset", false },
	TRANSITION_DURATION { "transition-duration", false },
	TRANSITION_EASING { "transition-timing-function", false },
}

<* The longhand property named `name`. @return? STYLE_UNKNOWN_PROPERTY *>
fn StyleProp? style_prop_from_css(String name)
{
	foreach (p : StyleProp::values) if (p.css == name) return p;
	return STYLE_UNKNOWN_PROPERTY~;
}

<* The bit of `p` in `StyleProps.set`. *>
fn ulong prop_bit(StyleProp p) @inline => 1UL << p.ordinal;
<* The property `i` places after `first` (the next box side or corner). *>
fn StyleProp prop_offset(StyleProp first, int i) @inline => StyleProp::from_ordinal(first.ordinal + i);

<* The bits of all inherited properties. *>
fn ulong inherited_prop_mask()
{
	ulong m;
	foreach (p : StyleProp::values) if (p.inherited) m |= prop_bit(p);
	return m;
}

<*
 A set of property values: what one rule declares, or the cascaded result for a widget. Only the properties
 whose bit is in `set` have a value. Strings (`font_family.name`, `background_image`) are borrowed from the
 `StyleSheet` that declared them.
*>
struct StyleProps
{
	ulong set;                       // one bit per `StyleProp` (see `has`)
	StyleFill background;
	float[<4>] border_width;         // top right bottom left
	Color32[4] border_color;         // top right bottom left
	float[<4>] radius;               // top-left top-right bottom-right bottom-left
	BoxShadow[STYLE_MAX_SHADOWS] shadows;
	char shadow_count;
	float[<4>] padding;              // top right bottom left
	float[<4>] margin;               // top right bottom left
	float width;
	float height;
	float min_width;
	float min_height;
	float max_width;
	float max_height;
	Color32 color;                   // text and foreground
	Color32 accent_color;            // check marks, handles, knobs, filled bars
	float stroke_width;              // foreground stroke width
	float font_size;
	FontFamily font_family;
	float font_weight;               // 100..900; 400 normal, 700 bold (emulated)
	float letter_spacing;
	Align text_align;
	float opacity;
	float expansion;
	String background_image;         // `texture:<name>` (see `Context.register_style_texture`) or an image uri
	float[<4>] background_slice;     // nine-slice insets in texture pixels: top right bottom left
	Color32 background_tint;
	CursorIcon cursor;
	float outline_width;
	Color32 outline_color;
	float outline_offset;
	float transition_duration;       // seconds
	StyleEasing transition_easing;
}

<* Does this set have a value for `p`? *>
fn bool StyleProps.has(&self, StyleProp p) => (self.set & prop_bit(p)) != 0;
<* Does it have a value for any property? *>
fn bool StyleProps.is_empty(&self) => self.set == 0;
<* Does it set any of the four box sides of the group starting at `first` (e.g. `PADDING_TOP`)? *>
fn bool StyleProps.has_any_side(&self, StyleProp first)
{
	for (int i = 0; i < 4; i++) if (self.has(prop_offset(first, i))) return true;
	return false;
}

<* Copy the value of `p` from `src`. *>
fn void StyleProps.copy_prop(&self, StyleProps* src, StyleProp p)
{
	self.set |= prop_bit(p);
	switch (p)
	{
		case BACKGROUND: self.background = src.background;
		case BORDER_TOP_WIDTH: self.border_width[0] = src.border_width[0];
		case BORDER_RIGHT_WIDTH: self.border_width[1] = src.border_width[1];
		case BORDER_BOTTOM_WIDTH: self.border_width[2] = src.border_width[2];
		case BORDER_LEFT_WIDTH: self.border_width[3] = src.border_width[3];
		case BORDER_TOP_COLOR: self.border_color[0] = src.border_color[0];
		case BORDER_RIGHT_COLOR: self.border_color[1] = src.border_color[1];
		case BORDER_BOTTOM_COLOR: self.border_color[2] = src.border_color[2];
		case BORDER_LEFT_COLOR: self.border_color[3] = src.border_color[3];
		case RADIUS_TOP_LEFT: self.radius[0] = src.radius[0];
		case RADIUS_TOP_RIGHT: self.radius[1] = src.radius[1];
		case RADIUS_BOTTOM_RIGHT: self.radius[2] = src.radius[2];
		case RADIUS_BOTTOM_LEFT: self.radius[3] = src.radius[3];
		case BOX_SHADOW:
			self.shadows = src.shadows;
			self.shadow_count = src.shadow_count;
		case PADDING_TOP: self.padding[0] = src.padding[0];
		case PADDING_RIGHT: self.padding[1] = src.padding[1];
		case PADDING_BOTTOM: self.padding[2] = src.padding[2];
		case PADDING_LEFT: self.padding[3] = src.padding[3];
		case MARGIN_TOP: self.margin[0] = src.margin[0];
		case MARGIN_RIGHT: self.margin[1] = src.margin[1];
		case MARGIN_BOTTOM: self.margin[2] = src.margin[2];
		case MARGIN_LEFT: self.margin[3] = src.margin[3];
		case WIDTH: self.width = src.width;
		case HEIGHT: self.height = src.height;
		case MIN_WIDTH: self.min_width = src.min_width;
		case MIN_HEIGHT: self.min_height = src.min_height;
		case MAX_WIDTH: self.max_width = src.max_width;
		case MAX_HEIGHT: self.max_height = src.max_height;
		case COLOR: self.color = src.color;
		case ACCENT_COLOR: self.accent_color = src.accent_color;
		case STROKE_WIDTH: self.stroke_width = src.stroke_width;
		case FONT_SIZE: self.font_size = src.font_size;
		case FONT_FAMILY: self.font_family = src.font_family;
		case FONT_WEIGHT: self.font_weight = src.font_weight;
		case LETTER_SPACING: self.letter_spacing = src.letter_spacing;
		case TEXT_ALIGN: self.text_align = src.text_align;
		case OPACITY: self.opacity = src.opacity;
		case EXPANSION: self.expansion = src.expansion;
		case BACKGROUND_IMAGE: self.background_image = src.background_image;
		case BACKGROUND_SLICE: self.background_slice = src.background_slice;
		case BACKGROUND_TINT: self.background_tint = src.background_tint;
		case CURSOR: self.cursor = src.cursor;
		case OUTLINE_WIDTH: self.outline_width = src.outline_width;
		case OUTLINE_COLOR: self.outline_color = src.outline_color;
		case OUTLINE_OFFSET: self.outline_offset = src.outline_offset;
		case TRANSITION_DURATION: self.transition_duration = src.transition_duration;
		case TRANSITION_EASING: self.transition_easing = src.transition_easing;
	}
}

<* Lay the values of `src` over this set (only those in `mask`, e.g. `inherited_prop_mask()`): the cascade step. *>
fn void StyleProps.apply(&self, StyleProps* src, ulong mask = ulong::max)
{
	ulong bits = src.set & mask;
	if (bits == 0) return;
	foreach (p : StyleProp::values)
	{
		if ((bits & prop_bit(p)) != 0) self.copy_prop(src, p);
	}
}

<* `base` with the padding sides set here (rounded to whole points, as `Margin` stores them). *>
fn Margin StyleProps.padding_or(&self, Margin base) => self.sides_or(StyleProp.PADDING_TOP, self.padding, base);
<* `base` with the margin sides set here. *>
fn Margin StyleProps.margin_or(&self, Margin base) => self.sides_or(StyleProp.MARGIN_TOP, self.margin, base);

<* Shared part of `padding_or` / `margin_or`. *>
fn Margin StyleProps.sides_or(&self, StyleProp first, float[<4>] v, Margin base) @private
{
	if (self.has(prop_offset(first, 0))) base.top = side_to_ichar(v[0]);
	if (self.has(prop_offset(first, 1))) base.right = side_to_ichar(v[1]);
	if (self.has(prop_offset(first, 2))) base.bottom = side_to_ichar(v[2]);
	if (self.has(prop_offset(first, 3))) base.left = side_to_ichar(v[3]);
	return base;
}

fn ichar side_to_ichar(float v) @private => (ichar)math::clamp(math::round(v), -128.0f, 127.0f);

<* `base` with this set's font size and family. *>
fn FontId StyleProps.font_or(&self, FontId base)
{
	if (self.has(FONT_SIZE)) base.size = self.font_size;
	if (self.has(FONT_FAMILY)) base.family = self.font_family;
	return base;
}

<* Does it change the font? *>
fn bool StyleProps.has_font(&self) => self.has(FONT_SIZE) || self.has(FONT_FAMILY);

<* `size` set to the fixed sizes, grown to the min sizes and shrunk to the max sizes set here. *>
fn Vec2 StyleProps.constrain_size(&self, Vec2 size)
{
	if (self.has(WIDTH)) size.x = self.width;
	if (self.has(HEIGHT)) size.y = self.height;
	if (self.has(MIN_WIDTH)) size.x = math::max(size.x, self.min_width);
	if (self.has(MIN_HEIGHT)) size.y = math::max(size.y, self.min_height);
	if (self.has(MAX_WIDTH)) size.x = math::min(size.x, self.max_width);
	if (self.has(MAX_HEIGHT)) size.y = math::min(size.y, self.max_height);
	return size;
}

<* The horizontal offset used to emulate a bolder `font-weight` (text painted twice): 0 at 450 and below. *>
fn float StyleProps.faux_bold_offset(&self, float font_size)
{
	if (!self.has(FONT_WEIGHT) || self.font_weight <= 450.0f) return 0.0f;
	return math::clamp((self.font_weight - 400.0f) / 300.0f, 0.0f, 2.0f) * math::max(font_size, 8.0f) / 28.0f;
}

// ---------------------------------------------------------------------------
// The animatable look

<*
 The concrete, animatable values a widget is painted with: egui's `WidgetVisuals` laid under the cascaded
 properties. Transitions interpolate these.
*>
struct LookValues
{
	StyleFill fill;
	float[<4>] border_width;         // top right bottom left
	Color32[4] border_color;
	float[<4>] radius;               // top-left top-right bottom-right bottom-left
	BoxShadow[STYLE_MAX_SHADOWS] shadows;
	char shadow_count;
	Color32 text_color;
	Color32 accent_color;
	float stroke_width;
	float expansion;
	float opacity;
	float outline_width;
	Color32 outline_color;
	float outline_offset;
	float width;                     // 0: not set
	float height;                    // 0: not set
}

<* The values of egui's `WidgetVisuals` (the base layer). *>
fn LookValues look_values_from_visuals(WidgetVisuals* v)
{
	return {
		.fill = style_fill::solid(v.bg_fill),
		.border_width = { v.bg_stroke.width, v.bg_stroke.width, v.bg_stroke.width, v.bg_stroke.width },
		.border_color = { v.bg_stroke.color, v.bg_stroke.color, v.bg_stroke.color, v.bg_stroke.color },
		.radius = { v.corner_radius.nw, v.corner_radius.ne, v.corner_radius.se, v.corner_radius.sw },
		.text_color = v.fg_stroke.color,
		.accent_color = v.fg_stroke.color,
		.stroke_width = v.fg_stroke.width,
		.expansion = v.expansion,
		.opacity = 1.0f,
	};
}

<* Lay the visual properties of `p` over these values. *>
fn void LookValues.apply_props(&self, StyleProps* p)
{
	if (p.has(BACKGROUND)) self.fill = p.background;
	for (int i = 0; i < 4; i++)
	{
		if (p.has(prop_offset(BORDER_TOP_WIDTH, i))) self.border_width[i] = p.border_width[i];
		if (p.has(prop_offset(BORDER_TOP_COLOR, i))) self.border_color[i] = p.border_color[i];
		if (p.has(prop_offset(RADIUS_TOP_LEFT, i))) self.radius[i] = p.radius[i];
	}
	if (p.has(BOX_SHADOW))
	{
		self.shadows = p.shadows;
		self.shadow_count = p.shadow_count;
	}
	if (p.has(COLOR))
	{
		self.text_color = p.color;
		if (!p.has(ACCENT_COLOR)) self.accent_color = p.color;
	}
	if (p.has(ACCENT_COLOR)) self.accent_color = p.accent_color;
	if (p.has(STROKE_WIDTH)) self.stroke_width = p.stroke_width;
	if (p.has(EXPANSION)) self.expansion = p.expansion;
	if (p.has(OPACITY)) self.opacity = p.opacity;
	if (p.has(OUTLINE_WIDTH)) self.outline_width = p.outline_width;
	if (p.has(OUTLINE_COLOR)) self.outline_color = p.outline_color;
	if (p.has(OUTLINE_OFFSET)) self.outline_offset = p.outline_offset;
	if (p.has(WIDTH)) self.width = p.width;
	if (p.has(HEIGHT)) self.height = p.height;
}

<* Interpolate every value towards `to` (`t` already eased). Shadow lists of different lengths fade the missing ones in or out. *>
fn LookValues LookValues.lerp(&self, LookValues* to, float t)
{
	if (t <= 0.0f) return *self;
	if (t >= 1.0f) return *to;
	LookValues r = *to;
	r.fill = self.fill.lerp(to.fill, t);
	r.border_width = self.border_width + (to.border_width - self.border_width) * t;
	r.radius = self.radius + (to.radius - self.radius) * t;
	for (int i = 0; i < 4; i++) r.border_color[i] = lerp_color32(self.border_color[i], to.border_color[i], t);
	char n = math::max(self.shadow_count, to.shadow_count);
	for (char i = 0; i < n; i++)
	{
		BoxShadow a = i < self.shadow_count ? self.shadows[i] : to.shadows[i];
		BoxShadow b = i < to.shadow_count ? to.shadows[i] : self.shadows[i];
		if (i >= self.shadow_count) a.color = color32::TRANSPARENT;
		if (i >= to.shadow_count) b.color = color32::TRANSPARENT;
		r.shadows[i] = a.lerp(b, t);
	}
	r.shadow_count = n;
	r.text_color = lerp_color32(self.text_color, to.text_color, t);
	r.accent_color = lerp_color32(self.accent_color, to.accent_color, t);
	r.stroke_width = emath::lerp(self.stroke_width, to.stroke_width, t);
	r.expansion = emath::lerp(self.expansion, to.expansion, t);
	r.opacity = emath::lerp(self.opacity, to.opacity, t);
	r.outline_width = emath::lerp(self.outline_width, to.outline_width, t);
	r.outline_color = lerp_color32(self.outline_color, to.outline_color, t);
	r.outline_offset = emath::lerp(self.outline_offset, to.outline_offset, t);
	r.width = emath::lerp(self.width, to.width, t);
	r.height = emath::lerp(self.height, to.height, t);
	return r;
}

<* Equal values (a transition starts when the target stops being equal to the last one). *>
fn bool LookValues.eq(&self, LookValues* o)
{
	if (!self.fill.eq(&o.fill)) return false;
	if (self.border_width != o.border_width || self.radius != o.radius) return false;
	for (int i = 0; i < 4; i++) if (self.border_color[i] != o.border_color[i]) return false;
	if (self.shadow_count != o.shadow_count) return false;
	for (char i = 0; i < self.shadow_count; i++) if (!self.shadows[i].eq(o.shadows[i])) return false;
	return self.text_color == o.text_color && self.accent_color == o.accent_color && self.stroke_width == o.stroke_width
		&& self.expansion == o.expansion && self.opacity == o.opacity && self.outline_width == o.outline_width
		&& self.outline_color == o.outline_color && self.outline_offset == o.outline_offset
		&& self.width == o.width && self.height == o.height;
}

<* Are all four border sides the same width and color? *>
fn bool LookValues.uniform_border(&self)
{
	for (int i = 1; i < 4; i++)
	{
		if (self.border_width[i] != self.border_width[0] || self.border_color[i] != self.border_color[0]) return false;
	}
	return true;
}

<* The corner radius as egui's `CornerRadius` (rounded to whole points). *>
fn CornerRadius LookValues.corner_radius(&self)
{
	float[<4>] r = math::clamp(self.radius, (float[<4>]){ 0, 0, 0, 0 }, (float[<4>]){ 255, 255, 255, 255 });
	return { .nw = (char)math::round(r[0]), .ne = (char)math::round(r[1]), .se = (char)math::round(r[2]), .sw = (char)math::round(r[3]) };
}

<* The color with this look's opacity applied. *>
fn Color32 LookValues.fade(&self, Color32 c) => self.opacity < 1.0f ? c.gamma_multiply(math::max(self.opacity, 0.0f)) : c;
