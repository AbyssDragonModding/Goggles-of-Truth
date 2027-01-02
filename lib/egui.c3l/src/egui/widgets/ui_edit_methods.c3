<*
 Ui convenience methods for the value and text editing widgets (egui/src/ui.rs).
 `Ui.text_edit_singleline`, `Ui.text_edit_multiline` and `Ui.color_edit_button_srgba` live in ui.c3.
*>
module egui;
import emath, ecolor, std::math @norecurse;

<*
 A TextEdit for code editing, over a `TextBuffer` or `DString*`. Rust: `Ui::code_editor`.

 This will be multiline, monospace, and will insert tabs instead of moving focus.

 See also `TextEdit.code_editor`.
*>
macro Response Ui.code_editor(&self, text) => text_edit::multiline(text).code_editor().ui(self);

<*
 Modify an angle. The given angle should be in radians, but is shown to the user in degrees.
 The angle is NOT wrapped, so the user may select, for instance, 720 degrees (two turns). Rust: `Ui::drag_angle`.
*>
fn Response Ui.drag_angle(&self, float* radians)
{
	float degrees = *radians * (float)(180.0 / math::PI);
	Response response = drag_value::new(&degrees).speed(1.0).suffix("°").ui(self);
	// only touch `*radians` if we actually changed the degree value
	if (degrees != *radians * (float)(180.0 / math::PI))
	{
		*radians = degrees * (float)(math::PI / 180.0);
		response.mark_changed();
	}
	return response;
}

<*
 Modify an angle. The given angle should be in radians, but is shown to the user in fractions of one Tau
 (i.e. fractions of one turn). The angle is NOT wrapped, so the user may select, for instance, two Tau
 (720 degrees). Rust: `Ui::drag_angle_tau`.
*>
fn Response Ui.drag_angle_tau(&self, float* radians)
{
	const float TAU = (float)(2.0 * math::PI);
	float taus = *radians / TAU;
	Response response = drag_value::new(&taus).speed(0.01).suffix("τ").ui(self);
	if (self.style.explanation_tooltips) response = response.on_hover_text("1τ = one turn, 0.5τ = half a turn, etc. 0.25τ = 90°");
	// only touch `*radians` if we actually changed the value
	if (taus != *radians / TAU)
	{
		*radians = taus * TAU;
		response.mark_changed();
	}
	return response;
}

<*
 Shows a button with the given color. If the user clicks the button, a full color picker is shown (with blend
 alpha). Rust: `Ui::color_edit_button_hsva`.
*>
fn Response Ui.color_edit_button_hsva(&self, Hsva* hsva) => color_picker::color_edit_button_hsva(self, hsva, ONLY_BLEND);
<*
 Shows a button with the given color. If the user clicks the button, a full color picker is shown.
 The given color is in `sRGB` space. Rust: `Ui::color_edit_button_srgb`.
*>
fn Response Ui.color_edit_button_srgb(&self, char[<3>]* srgb) => color_picker::color_edit_button_srgb(self, srgb);
<*
 Shows a button with the given color. If the user clicks the button, a full color picker is shown.
 The given color is in linear RGB space. Rust: `Ui::color_edit_button_rgb`.
*>
fn Response Ui.color_edit_button_rgb(&self, float[<3>]* rgb) => color_picker::color_edit_button_rgb(self, rgb);

<*
 Shows a button with the given color. If the user clicks the button, a full color picker is shown.
 The given color is in `sRGBA` space with premultiplied alpha. Rust: `Ui::color_edit_button_srgba_premultiplied`.
*>
fn Response Ui.color_edit_button_srgba_premultiplied(&self, char[<4>]* srgba)
{
	Color32 color = color32::from_rgba_premultiplied((*srgba)[0], (*srgba)[1], (*srgba)[2], (*srgba)[3]);
	Response response = self.color_edit_button_srgba(&color);
	*srgba = color.to_array();
	return response;
}

<*
 Shows a button with the given color. If the user clicks the button, a full color picker is shown.
 The given color is in `sRGBA` space without premultiplied alpha. If unsure what "premultiplied alpha" is, then
 this is probably the function you want to use. Rust: `Ui::color_edit_button_srgba_unmultiplied`.
*>
fn Response Ui.color_edit_button_srgba_unmultiplied(&self, char[<4>]* srgba)
{
	Rgba rgba = rgba::from_srgba_unmultiplied((*srgba)[0], (*srgba)[1], (*srgba)[2], (*srgba)[3]);
	Response response = color_picker::color_edit_button_rgba(self, &rgba, ONLY_BLEND);
	*srgba = rgba.to_srgba_unmultiplied();
	return response;
}

<*
 Shows a button with the given color. If the user clicks the button, a full color picker is shown.
 The given color is in linear RGBA space with premultiplied alpha (additive allowed).
 Rust: `Ui::color_edit_button_rgba_premultiplied`.
*>
fn Response Ui.color_edit_button_rgba_premultiplied(&self, float[<4>]* rgba_premul)
{
	Rgba rgba = rgba::from_rgba_premultiplied((*rgba_premul)[0], (*rgba_premul)[1], (*rgba_premul)[2], (*rgba_premul)[3]);
	Response response = color_picker::color_edit_button_rgba(self, &rgba, BLEND_OR_ADDITIVE);
	*rgba_premul = (float[<4>])rgba;
	return response;
}

<*
 Shows a button with the given color. If the user clicks the button, a full color picker is shown.
 The given color is in linear RGBA space without premultiplied alpha. If unsure, what "premultiplied alpha" is,
 then this is probably the function you want to use. Rust: `Ui::color_edit_button_rgba_unmultiplied`.
*>
fn Response Ui.color_edit_button_rgba_unmultiplied(&self, float[<4>]* rgba_unmul)
{
	Rgba rgba = rgba::from_rgba_unmultiplied((*rgba_unmul)[0], (*rgba_unmul)[1], (*rgba_unmul)[2], (*rgba_unmul)[3]);
	Response response = color_picker::color_edit_button_rgba(self, &rgba, ONLY_BLEND);
	*rgba_unmul = rgba.to_rgba_unmultiplied();
	return response;
}
