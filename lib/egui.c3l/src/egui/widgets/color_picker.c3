<*
 Color picker widgets.

 Color picker (egui/src/widgets/color_picker.rs): a color swatch button that opens an HSVA picker.

   ui.color_edit_button_srgba(&app.color);       // Color32 (premultiplied sRGBA)
   color_picker::color_picker_hsva_2d(ui, &hsva); // the picker itself, inline
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* What options to show for alpha. Rust: `egui::color_picker::Alpha`. *>
enum Alpha : char
{
	OPAQUE,  // set alpha to 1.0, and show no option for it
	ONLY_BLEND,  // only show normal blend options for alpha
	BLEND_OR_ADDITIVE,  // show both blend and additive options
}

<*
 Mesh resolution of the gradient rectangles (Rust: the resolution of the color slider gradients).
 We need at least 6 for hues, and more for smooth 2D areas.
 Should always be a multiple of 6 to hit the peak hues in HSV/HSL (every 60 degrees).
*>
const int N_GRADIENT = 6;    // mesh resolution of the gradient rectangles

<* Remembered while the picker is open, so the hue survives gray colors. *>
struct ColorPickerState
{
	HsvaGamma hsva;  // the color being edited
	Color32 last_color;  // to detect outside changes
	bool initialized;
}

<* A checkerboard behind transparent colors. *>
fn void paint_checkers(Painter* painter, Rect rect)
{
	Color32 dark = color32::from_gray(32);
	Color32 bright = color32::from_gray(128);
	float size = math::max(rect.height() * 0.5f, 1.0f);
	painter.rect_filled(rect, {}, dark);
	int nx = (int)math::ceil(rect.width() / size);
	int ny = (int)math::ceil(rect.height() / size);
	for (int y = 0; y < ny; y++)
	{
		for (int x = (y % 2); x < nx; x += 2)
		{
			Rect r = rect::from_min_size(rect.min + (Vec2){ (float)x * size, (float)y * size }, vec2::splat(size)).intersect(rect);
			painter.rect_filled(r, {}, bright);
		}
	}
}

<* Show a color with background checkers to demonstrate transparency (if any). Rust: `color_picker::show_color_at`. *>
fn void show_color_at(Painter* painter, Color32 color, Rect rect)
{
	if (color.is_opaque())
	{
		painter.rect_filled(rect, {}, color);
		return;
	}
	// Left half: the color over a checkerboard; right half: opaque.
	Rect left = rect.with_max_x(rect.center().x);
	Rect right = rect.with_min_x(rect.center().x);
	paint_checkers(painter, left);
	painter.rect_filled(left, {}, color);
	painter.rect_filled(right, {}, color.to_opaque());
}

<* A small button showing a color. *>
fn Response color_button(Ui* ui, Color32 color, bool open)
{
	Vec2 size = { ui.style.spacing.interact_size.y * 2.0f, ui.style.spacing.interact_size.y };
	// Styling framework (null without a stylesheet): `width` / `height`.
	if (StyleProps* sp = ui.style_props(COLOR_BUTTON, {}, { .open = open })) size = sp.constrain_size(size);
	Response r = ui.allocate_response(size, SENSE_CLICK);
	WidgetVisuals v = open ? ui.style.visuals.widgets.open : ui.style.interact(&r);
	CornerRadius radius = v.corner_radius.at_most(2);
	v.corner_radius = radius;
	// Styling framework: border, corner radii and expansion (the swatch keeps its color).
	if (ui.style_widget(COLOR_BUTTON, &r, &v, {}, { .open = open })) radius = v.corner_radius;
	Rect rect = r.rect.expand(v.expansion);
	show_color_at(&ui.painter, color, rect);
	ui.painter.rect_stroke(rect, radius, v.bg_stroke, INSIDE);
	return r;
}

<* A color gradient; `mode` 0: saturation/value plane, 1: hue strip, 2: alpha strip. *>
fn void paint_gradient(Painter* painter, Rect rect, HsvaGamma base, int mode)
{
	Mesh mesh = mesh::new(painter.ctx.frame_alloc);
	int n = N_GRADIENT * 4;
	int rows = mode == 0 ? n : 1;   // mode 0: saturation/value plane, 1: hue strip, 2: alpha strip
	for (int yi = 0; yi <= rows; yi++)
	{
		for (int xi = 0; xi <= n; xi++)
		{
			float x = (float)xi / (float)n;
			float y = (float)yi / (float)rows;
			HsvaGamma c = base;
			switch (mode)
			{
				case 0:
					c.y = x;
					c.z = 1.0f - y;
					c.a = 1.0f;
				case 1:
					c.x = x;
					c.y = 1.0f;
					c.z = 1.0f;
					c.a = 1.0f;
				default:
					c.a = x;
			}
			Pos2 pos = { emath::lerp(rect.min.x, rect.max.x, x), emath::lerp(rect.min.y, rect.max.y, y) };
			mesh.colored_vertex(pos, c.to_color32());
			if (xi > 0 && yi > 0)
			{
				uint i = (uint)(yi * (n + 1) + xi);
				uint w = (uint)(n + 1);
				mesh.add_triangle(i - w - 1, i - w, i);
				mesh.add_triangle(i - w - 1, i, i - 1);
			}
		}
	}
	painter.add(shape::mesh(mesh));
}

<* A slider over a gradient strip; `value` in 0..1. *>
fn Response color_slider_1d(Ui* ui, float* value, HsvaGamma hsva, int mode)
{
	Vec2 size = { ui.style.spacing.slider_width * 1.5f, ui.style.spacing.interact_size.y };
	Response r = ui.allocate_response(size, SENSE_CLICK_AND_DRAG);
	Rect rect = r.rect;
	Pos2? p = r.interact_pointer_pos();
	if (try p)
	{
		if (r.is_pointer_button_down_on() || r.dragged())
		{
			float nv = math::clamp((p.x - rect.min.x) / rect.width(), 0.0f, 1.0f);
			if (nv != *value)
			{
				*value = nv;
				r.mark_changed();
			}
		}
	}
	if (mode == 2) paint_checkers(&ui.painter, rect);
	paint_gradient(&ui.painter, rect, hsva, mode);
	WidgetVisuals v = ui.style.interact(&r);
	ui.painter.rect_stroke(rect, {}, v.bg_stroke, INSIDE);
	// Marker
	float x = emath::lerp(rect.min.x, rect.max.x, *value);
	Pos2[] tri = alloc::new_array(ui.ctx.frame_alloc, Pos2, 3);
	tri[0] = { x, rect.center().y };
	tri[1] = { x + 6.0f, rect.max.y };
	tri[2] = { x - 6.0f, rect.max.y };
	ui.painter.convex_polygon(tri, ui.style.visuals.strong_text_color(), { 1.0f, v.bg_fill });
	return r;
}

<*
 The saturation/value square: the x axis is saturation and the y axis is value (both 0.0-1.0).

 The colors are:
 * top-left: white (s: 0.0, v: 1.0)
 * top-right: fully saturated color (s: 1.0, v: 1.0)
 * bottom-right: black (s: 0.0, v: 1.0)
*>
fn Response color_slider_2d(Ui* ui, HsvaGamma* hsva)
{
	float side = ui.style.spacing.slider_width * 1.5f;
	Response r = ui.allocate_response({ side, side }, SENSE_CLICK_AND_DRAG);
	Rect rect = r.rect;
	Pos2? p = r.interact_pointer_pos();
	if (try p)
	{
		if (r.is_pointer_button_down_on() || r.dragged())
		{
			hsva.y = math::clamp((p.x - rect.min.x) / rect.width(), 0.0f, 1.0f);
			hsva.z = 1.0f - math::clamp((p.y - rect.min.y) / rect.height(), 0.0f, 1.0f);
			r.mark_changed();
		}
	}
	paint_gradient(&ui.painter, rect, *hsva, 0);
	WidgetVisuals v = ui.style.interact(&r);
	ui.painter.rect_stroke(rect, {}, v.bg_stroke, INSIDE);
	Pos2 c = { emath::lerp(rect.min.x, rect.max.x, hsva.y), emath::lerp(rect.min.y, rect.max.y, 1.0f - hsva.z) };
	Color32 ring = hsva.z > 0.5f ? color32::BLACK : color32::WHITE;
	ui.painter.circle_stroke(c, rect.width() / 24.0f, { 1.5f, ring });
	return r;
}

<*
 An HSVA color picker (saturation/value square, hue and alpha strips). Returns true if changed. Rust: `color_picker_hsva_2d`.
*>
fn bool color_picker_hsva_2d(Ui* ui, HsvaGamma* hsva, bool with_alpha = true)
{
	bool changed = false;
	ui.@vertical(; Ui* v)
	{
		changed |= color_slider_2d(v, hsva).changed();
		changed |= color_slider_1d(v, &(*hsva)[0], *hsva, 1).changed();
		if (with_alpha) changed |= color_slider_1d(v, &(*hsva)[3], *hsva, 2).changed();
	};
	return changed;
}

<*
 Edit a premultiplied sRGBA color with a picker. Returns true if changed. Rust: `color_picker_color32`.
*>
fn bool color_picker_color32(Ui* ui, Color32* color, bool with_alpha = true)
{
	ColorPickerState* st = ui.ctx.memory().data.get_or_default(ui.id.with("__color_picker"), ColorPickerState);
	if (!st.initialized || !st.last_color.same_as(*color))
	{
		st.hsva = color.to_hsva().to_gamma();
		st.initialized = true;
	}
	bool changed = color_picker_hsva_2d(ui, &st.hsva, with_alpha);
	if (changed) *color = st.hsva.to_color32();
	st.last_color = *color;

	// Numeric sRGBA readout.
	Color32 unmul = color.to_srgba_unmultiplied();
	ui.label(ui.ctx.format("sRGBA: %d %d %d %d   #%02X%02X%02X%02X", unmul[0], unmul[1], unmul[2], unmul[3],
	                       unmul[0], unmul[1], unmul[2], unmul[3]));
	return changed;
}

struct ColorEditCall @private
{
	Color32* color;
	bool changed;
}

<* Shows a button with the given color. If the user clicks the button, a full color picker is shown. Rust: `color_edit_button_srgba`. *>
fn Response color_edit_button_srgba_impl(Ui* ui, Color32* color)
{
	Id popup_id = ui.auto_id_with("__color_popup");
	bool open = ui.ctx.memory().is_popup_open(popup_id);
	Response r = color_button(ui, *color, open);
	if (r.clicked()) ui.ctx.memory().toggle_popup(popup_id);
	ColorEditCall call = { color, false };
	UiCall uc = { fn (Ui* ui, void* data) {
		ColorEditCall* c = data;
		c.changed = color_picker_color32(ui, c.color, true);
	}, &call, 0, false };
	show_popup_at(ui.ctx, popup_id, r.rect.left_bottom() + (Vec2){ 0, 2 }, &r, &uc, CLOSE_ON_CLICK_OUTSIDE);
	if (call.changed) r.mark_changed();
	return r;
}

<* The color being edited, remembered per color so the hue survives gray colors (Rust: the color cache). *>
struct ColorCacheEntry
{
	Hsva hsva;
}

fn Hsva color_cache_get(Ui* ui, Color32 srgba) @private
{
	Id key = id::new("__color_cache").with_int((ulong)(uint)bitcast(srgba, uint));
	ColorCacheEntry* e = ui.ctx.memory().data.get(key, ColorCacheEntry);
	return e ? e.hsva : srgba.to_hsva();
}

fn void color_cache_set(Ui* ui, Color32 srgba, Hsva hsva) @private
{
	Id key = id::new("__color_cache").with_int((ulong)(uint)bitcast(srgba, uint));
	ui.ctx.memory().data.get_or_default(key, ColorCacheEntry).hsva = hsva;
}

struct AlphaPickerCall @private
{
	HsvaGamma* hsvag;
	Alpha alpha;
	bool changed;
}

<* The picker contents for `alpha`: additive colors (negative alpha) get a blending toggle and no alpha strip. *>
fn bool color_picker_hsvag_2d(Ui* ui, HsvaGamma* hsvag, Alpha alpha) @private
{
	bool changed = false;
	bool additive = hsvag.a < 0.0f;
	if (alpha == BLEND_OR_ADDITIVE)
	{
		ui.@horizontal(; Ui* h)
		{
			h.label("Blending:");
			if (h.radio(!additive, "Normal").clicked() && additive)
			{
				hsvag.a = 1.0f;
				changed = true;
			}
			if (h.radio(additive, "Additive").clicked() && !additive)
			{
				hsvag.a = -1.0f;
				changed = true;
			}
		};
		additive = hsvag.a < 0.0f;
	}
	if (alpha == OPAQUE && hsvag.a != 1.0f && !additive)
	{
		hsvag.a = 1.0f;
		changed = true;
	}
	// no alpha control for additive colors
	bool show_alpha = alpha != OPAQUE && !additive;
	changed |= egui::color_picker_hsva_2d(ui, hsvag, show_alpha);
	return changed;
}

<* Show a color with background checkers to demonstrate transparency (if any). Rust: `color_picker::show_color`. *>
fn Response show_color(Ui* ui, Color32 color, Vec2 desired_size)
{
	Response response = ui.allocate_at_least(desired_size, SENSE_HOVER);
	if (ui.is_rect_visible(response.rect)) show_color_at(&ui.painter, color, response.rect);
	return response;
}

<* Shows a color picker where the user can change the given Hsva color. Returns true on change. Rust: `color_picker::color_picker_hsva_2d`. *>
fn bool color_picker_hsva_2d_alpha(Ui* ui, Hsva* hsva, Alpha alpha)
{
	HsvaGamma hsvag = hsva.to_gamma();
	color_picker_hsvag_2d(ui, &hsvag, alpha);
	Hsva new_hsva = hsvag.to_hsva();
	if (*hsva == new_hsva) return false;
	*hsva = new_hsva;
	return true;
}

<* Shows a color picker for a Color32. Returns true on change. Rust: `color_picker::color_picker_color32`. *>
fn bool color_picker_color32_alpha(Ui* ui, Color32* srgba, Alpha alpha)
{
	Hsva hsva = color_cache_get(ui, *srgba);
	bool changed = color_picker_hsva_2d_alpha(ui, &hsva, alpha);
	*srgba = hsva.to_color32();
	color_cache_set(ui, *srgba, hsva);
	return changed;
}

struct HsvaEditCall @private
{
	Hsva* hsva;
	Alpha alpha;
	bool changed;
}

<* Width of the sliders in the color popup. Rust: `COLOR_SLIDER_WIDTH`. *>
const float COLOR_SLIDER_WIDTH @private = 275.0f;

<* Shows a button with the given color. If the user clicks the button, a full color picker is shown (Hsva). Rust: `color_picker::color_edit_button_hsva`. *>
fn Response color_edit_button_hsva(Ui* ui, Hsva* hsva, Alpha alpha)
{
	Id popup_id = ui.auto_id_with("popup");
	bool open = ui.ctx.memory().is_popup_open(popup_id);
	Response button_response = color_button(ui, hsva.to_color32(), open);
	if (ui.style.explanation_tooltips) button_response = button_response.on_hover_text("Click to edit color");
	if (button_response.clicked()) ui.ctx.memory().toggle_popup(popup_id);
	HsvaEditCall call = { hsva, alpha, false };
	UiCall uc = { fn (Ui* ui, void* data) {
		HsvaEditCall* c = data;
		ui.style.spacing.slider_width = COLOR_SLIDER_WIDTH / 1.5f; // the picker squares are 1.5 slider widths
		c.changed = color_picker_hsva_2d_alpha(ui, c.hsva, c.alpha);
	}, &call, 0, false };
	show_popup_at(ui.ctx, popup_id, button_response.rect.left_bottom() + (Vec2){ 0, 2 }, &button_response, &uc, CLOSE_ON_CLICK_OUTSIDE);
	if (call.changed) button_response.mark_changed();
	return button_response;
}

<* Shows a button with the given color. If the user clicks the button, a full color picker is shown (Color32). Rust: `color_picker::color_edit_button_srgba`. *>
fn Response color_edit_button_srgba_alpha(Ui* ui, Color32* srgba, Alpha alpha)
{
	Hsva hsva = color_cache_get(ui, *srgba);
	Response response = color_edit_button_hsva(ui, &hsva, alpha);
	*srgba = hsva.to_color32();
	color_cache_set(ui, *srgba, hsva);
	return response;
}

<*
 Shows a button with the given color. If the user clicks the button, a full color picker is shown.
 The given color is in `sRGB` space (opaque bytes). Rust: `color_picker::color_edit_button_srgb`.
*>
fn Response color_edit_button_srgb(Ui* ui, char[<3>]* srgb)
{
	Color32 srgba = color32::from_rgb((*srgb)[0], (*srgb)[1], (*srgb)[2]);
	Response response = color_edit_button_srgba_alpha(ui, &srgba, OPAQUE);
	*srgb = srgba.rgb;
	return response;
}

<* Shows a button with the given linear Rgba color. If the user clicks the button, a full color picker is shown. Rust: `color_picker::color_edit_button_rgba`. *>
fn Response color_edit_button_rgba(Ui* ui, Rgba* rgba, Alpha alpha)
{
	Hsva hsva = color_cache_get(ui, rgba.to_color32());
	if (hsva.to_rgba_premultiplied() != *rgba) hsva = rgba.to_hsva();
	Response response = color_edit_button_hsva(ui, &hsva, alpha);
	*rgba = hsva.to_rgba_premultiplied();
	color_cache_set(ui, rgba.to_color32(), hsva);
	return response;
}

<* Shows a button with the given opaque linear RGB color. If the user clicks the button, a full color picker is shown. Rust: `color_picker::color_edit_button_rgb`. *>
fn Response color_edit_button_rgb(Ui* ui, float[<3>]* rgb)
{
	Rgba rgba = { (*rgb)[0], (*rgb)[1], (*rgb)[2], 1.0f };
	Response response = color_edit_button_rgba(ui, &rgba, OPAQUE);
	*rgb = rgba.rgb;
	return response;
}

module egui::color_picker;
import egui, ecolor, emath;

<* Show a color with background checkers to demonstrate transparency. Rust: `color_picker::show_color`. *>
fn Response show_color(Ui* ui, Color32 color, Vec2 desired_size) => egui::show_color(ui, color, desired_size);
<* Show a color with background checkers. Rust: `color_picker::show_color_at`. *>
fn void show_color_at(Painter* painter, Color32 color, Rect rect) => egui::show_color_at(painter, color, rect);
<* An Hsva color picker. Returns true on change. Rust: `color_picker::color_picker_hsva_2d`. *>
fn bool color_picker_hsva_2d(Ui* ui, Hsva* hsva, Alpha alpha) => egui::color_picker_hsva_2d_alpha(ui, hsva, alpha);

<* A Color32 picker; `alpha` is an `Alpha` (or a bool: with an alpha strip or opaque). Rust: `color_picker::color_picker_color32`. *>
macro bool color_picker_color32(Ui* ui, Color32* color, alpha = Alpha.ONLY_BLEND)
{
	$if $Typeof(alpha)::typeid == bool::typeid:
		return egui::color_picker_color32_alpha(ui, color, alpha ? Alpha.ONLY_BLEND : Alpha.OPAQUE);
	$else
		return egui::color_picker_color32_alpha(ui, color, alpha);
	$endif
}

<* Shows a button with the given color. If the user clicks the button, a full color picker is shown (Hsva). Rust: `color_picker::color_edit_button_hsva`. *>
fn Response color_edit_button_hsva(Ui* ui, Hsva* hsva, Alpha alpha) => egui::color_edit_button_hsva(ui, hsva, alpha);
<* Shows a button with the given color. If the user clicks the button, a full color picker is shown (Color32, default: blend alpha). Rust: `color_picker::color_edit_button_srgba`. *>
fn Response color_edit_button_srgba(Ui* ui, Color32* srgba, Alpha alpha = ONLY_BLEND) => egui::color_edit_button_srgba_alpha(ui, srgba, alpha);
<* Shows a button with the given color. If the user clicks the button, a full color picker is shown. The given color is in `sRGB` space. Rust: `color_picker::color_edit_button_srgb`. *>
fn Response color_edit_button_srgb(Ui* ui, char[<3>]* srgb) => egui::color_edit_button_srgb(ui, srgb);
<* Shows a button with the given linear Rgba color. If the user clicks the button, a full color picker is shown. Rust: `color_picker::color_edit_button_rgba`. *>
fn Response color_edit_button_rgba(Ui* ui, Rgba* rgba, Alpha alpha) => egui::color_edit_button_rgba(ui, rgba, alpha);
<* Shows a button with the given opaque linear RGB color. If the user clicks the button, a full color picker is shown. Rust: `color_picker::color_edit_button_rgb`. *>
fn Response color_edit_button_rgb(Ui* ui, float[<3>]* rgb) => egui::color_edit_button_rgb(ui, rgb);
