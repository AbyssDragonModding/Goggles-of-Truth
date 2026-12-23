<*
 Ui methods needed by the widgets of `widgets.c3` that `ui.c3` does not have yet (egui/src/ui.rs).
*>
module egui;
import emath, ecolor, epaint;

<* Is this Ui inside a grid? Rust: `Ui::is_grid`. *>
fn bool Ui.is_grid(&self) => self.placer.grid != null;

<*
 Which wrap mode should the text use in this `Ui`? This is determined first by `Style.wrap_mode`, and then by
 the layout of this `Ui`.

 How text wraps by default here: the style's `wrap_mode` if set, else EXTEND in a grid and in horizontal
 layouts that don't wrap, WRAP otherwise (in a grid: WRAP if it has a maximum column width). Rust: `Ui::wrap_mode`.
 (The legacy `Style.wrap = false` also means EXTEND.)
*>
fn TextWrapMode Ui.wrap_mode(&self)
{
	if (self.style.has_wrap_mode) return self.style.wrap_mode;
	if (!self.style.wrap) return EXTEND;
	if (self.placer.grid) return self.placer.grid.wrap_text() ? WRAP : EXTEND;
	Layout* layout = &self.placer.layout;
	if (layout.is_vertical() || (layout.is_horizontal() && layout.main_wrap)) return WRAP;
	return EXTEND;
}

<* How to vertically align text (the vertical alignment of text within a row). Rust: `Ui::text_valign`. *>
fn Align Ui.text_valign(&self) => self.style.has_override_text_valign ? self.style.override_text_valign : self.placer.layout.vertical_align();

<*
 Can be used for culling: if `false`, then no part of `rect` will be visible on screen (in the clip rect, and the
 Ui not invisible). This is false if the whole `Ui` is invisible. Rust: `Ui::is_rect_visible`.
*>
fn bool Ui.is_rect_visible(&self, Rect rect) => self.is_visible() && rect.intersects(self.painter.clip_rect);

<* The height of a row of text in this text style. Rust: `Ui::text_style_height`. *>
fn float Ui.text_style_height(&self, TextStyle style) => self.ctx.fonts().row_height(style.resolve(&self.style));

<*
 Where text is placed horizontally, e.g. for adjusting the placement of something: left or right for horizontal
 layouts, else the cross alignment (as `Layout.horizontal_align`). Rust: `Layout::horizontal_placement`.
*>
fn Align Layout.horizontal_placement(&self)
{
	switch (self.main_dir)
	{
		case LEFT_TO_RIGHT: return MIN;
		case RIGHT_TO_LEFT: return MAX;
		default: return self.cross_align;
	}
}
