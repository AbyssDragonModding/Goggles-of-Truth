<*
 ComboBox: a drop-down list of choices (egui/src/containers/combo_box.rs). Grid is in grid.c3.

   combo_box::from_label("Fruit").selected_text(fruit_names[app.fruit]).show_ui(ui, fn (Ui* ui, void* app) {
       App* a = app;
       foreach (i, name : FRUIT_NAMES) ui.selectable_value(&a.fruit, i, name);
   }, app);
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<*
 Paints the icon of a combo box: `fn (ui, rect, visuals, is_open, user)`. Rust: `combo_box::IconPainter`.
*>
alias ComboIconPainter = fn void(Ui* ui, Rect rect, WidgetVisuals* visuals, bool is_open, void* user);

<* A drop-down selection menu with a label. Rust: `egui::ComboBox`. *>
struct ComboBox
{
	Id id;  // identifies the popup
	WidgetText label;  // shown to the right of the box
	String selected_text_;  // shown in the box
	bool has_width;  // is `width_` set
	float width_;
	float height_;  // maximum list height (0 = style default)
	ComboIconPainter icon_;  // custom icon (null: the default down-pointing triangle)
	void* icon_user;
	bool has_wrap_mode;  // is `wrap_mode_` set (else: `Ui.wrap_mode`)
	TextWrapMode wrap_mode_;
	bool has_close_behavior;  // is `close_behavior_` set (else: CLOSE_ON_CLICK)
	PopupCloseBehavior close_behavior_;
	StyleModifier popup_style_;  // applied to the style of the popup
}

<* What we show as the currently selected value. Rust: `ComboBox::selected_text`. *>
fn ComboBox ComboBox.selected_text(self, String t) { self.selected_text_ = t; return self; }
<* Set the outer width of the button and menu. Default is `Spacing.combo_width`. Rust: `ComboBox::width`. *>
fn ComboBox ComboBox.width(self, float w) { self.has_width = true; self.width_ = w; return self; }
<* Set the maximum outer height of the menu (it scrolls beyond that). Default is `Spacing.combo_height`. Rust: `ComboBox::height`. *>
fn ComboBox ComboBox.height(self, float h) { self.height_ = h; return self; }
<*
 Use the provided function to render a different `ComboBox` icon. Defaults to a down-pointing triangle
 that expands when the cursor is hovering over the `ComboBox`. Rust: `ComboBox::icon`.
*>
fn ComboBox ComboBox.icon(self, ComboIconPainter icon_fn, void* user = null) { self.icon_ = icon_fn; self.icon_user = user; return self; }
<*
 Controls the wrap mode used for the selected text. Rust: `ComboBox::wrap_mode`.

 By default, `Ui.wrap_mode` will be used, which can be overridden with `Style.wrap_mode`.
 Note that any newline in the text will always produce a new line.
*>
fn ComboBox ComboBox.wrap_mode(self, TextWrapMode m) { self.has_wrap_mode = true; self.wrap_mode_ = m; return self; }
<* Set `ComboBox.wrap_mode` to `WRAP`. Rust: `ComboBox::wrap`. *>
fn ComboBox ComboBox.wrap(self) => self.wrap_mode(WRAP);
<* Set `ComboBox.wrap_mode` to `TRUNCATE` (cut with "…"). Rust: `ComboBox::truncate`. *>
fn ComboBox ComboBox.truncate(self) => self.wrap_mode(TRUNCATE);
<* Controls the close behavior for the popup. By default, `CLOSE_ON_CLICK` will be used. Rust: `ComboBox::close_behavior`. *>
fn ComboBox ComboBox.close_behavior(self, PopupCloseBehavior b) { self.has_close_behavior = true; self.close_behavior_ = b; return self; }
<* Set the style of the popup menu. Could for example be used with `menu_style` to get the frame-less / menu button style. Rust: `ComboBox::popup_style`. *>
fn ComboBox ComboBox.popup_style(self, StyleModifier style) { self.popup_style_ = style; return self; }

struct ShowIndexCall @private
{
	usz* selected;
	usz len;
	ComboTextFn get;
	void* user;
	bool changed;
}

<* Text of item `index` for `ComboBox.show_index`. *>
alias ComboTextFn = fn String(usz index, void* user);

<*
 Show a list of items with the given selected index.
 The items are `get(0, user) .. get(len - 1, user)`; clicking one sets `*selected`.
 The response is marked changed when the selection changes. Rust: `ComboBox::show_index`.
 @require *selected < len || len == 0 : "selected index out of range"
*>
fn Response ComboBox.show_index(self, Ui* ui, usz* selected, usz len, ComboTextFn get, void* user = null)
{
	ComboBox slf = self.selected_text(len > 0 ? get(*selected, user) : "");
	ShowIndexCall call = { selected, len, get, user, false };
	Response response = slf.show_ui(ui, fn (Ui* ui, void* data) {
		ShowIndexCall* c = data;
		for (usz i = 0; i < c.len; i++)
		{
			if (ui.selectable_label(i == *c.selected, c.get(i, c.user)).clicked())
			{
				*c.selected = i;
				c.changed = true;
			}
		}
	}, &call).response;
	if (call.changed) response.mark_changed();
	return response;
}

struct ComboCall @private
{
	ComboBox* combo;
	UiFn add_contents;
	void* user;
	Response response;
}

<*
 Show the combo box; `menu_contents` fills the drop-down list (typically with selectable_value). Rust: `ComboBox::show_ui`.
 The result's `response` is that of the button and `inner` is `user` (Rust returns `inner: None` when
 the combo box is closed).
*>
fn InnerResponse ComboBox.show_ui(&self, Ui* ui, UiFn menu_contents, void* user = null)
{
	ComboCall call = { self, menu_contents, user, {} };
	ui.horizontal(fn (Ui* ui, void* data) {
		ComboCall* c = data;
		c.response = c.combo.button_ui(ui, c.add_contents, c.user);
		if (!c.combo.label.is_empty())
		{
			Response label_response = label::from_rich(c.combo.label).ui(ui);
			c.response.labelled_by(label_response.id);
		}
	}, &call);
	return { user, call.response };
}

<* Internal: the button and popup, without the label. *>
fn Response ComboBox.button_ui(&self, Ui* ui, UiFn menu_contents, void* user)
{
	Context* ctx = ui.ctx;
	Id popup_id = self.id.with("__popup");
	bool open = ctx.memory().is_popup_open(popup_id);
	Spacing* spacing = &ui.style.spacing;
	float width = self.has_width ? self.width_ : spacing.combo_width;
	float icon = spacing.icon_width;
	Vec2 padding = spacing.button_padding;
	TextWrapMode wrap_mode = self.has_wrap_mode ? self.wrap_mode_ : ui.wrap_mode();
	float wrap_width = math::max(width, ui.available_width()) - spacing.icon_spacing - icon - 2.0f * padding.x;
	if (wrap_mode != EXTEND) wrap_width = width - spacing.icon_spacing - icon - 2.0f * padding.x;
	Galley* galley = widget_text::from_str(self.selected_text_).into_galley(ui, &wrap_mode, math::max(wrap_width, 0.0f), font_selection::from_style(BUTTON));
	Vec2 desired = { math::max(width, galley.size().x + spacing.icon_spacing + icon + 2.0f * padding.x),
	                 math::max(spacing.interact_size.y, galley.size().y + 2.0f * padding.y) };
	Response r = ui.allocate_response(desired, SENSE_CLICK);
	if (r.clicked()) ctx.memory().toggle_popup(popup_id);
	r.widget_info_of({ .role = COMBO_BOX, .enabled = ui.is_enabled(), .has_current_text_value = true, .current_text_value = self.selected_text_ });

	WidgetVisuals v = open ? ui.style.visuals.widgets.open : ui.style.interact(&r);
	WidgetLook* look = ui.style_widget(COMBO_BOX, &r, &v, {}, { .open = open }); // styling framework (null without a stylesheet)
	if (!ui.paint_styled(look, r.rect.expand(v.expansion))) ui.painter.rect(r.rect.expand(v.expansion), v.corner_radius, v.weak_bg_fill, v.bg_stroke, INSIDE);
	Rect inner = r.rect.shrink2(padding);
	Painter clipped = ui.painter.with_clip_rect(inner.intersect(ui.painter.clip_rect));
	clipped.galley({ inner.min.x, inner.center().y - galley.size().y * 0.5f }, galley, v.text_color());

	Rect icon_rect = rect::from_center_size({ inner.max.x - icon * 0.5f, inner.center().y }, vec2::splat(icon)).expand(v.expansion);
	if (self.icon_)
	{
		self.icon_(ui, icon_rect, &v, open, self.icon_user);
	}
	else
	{
		combo_box::paint_default_icon(&ui.painter, icon_rect, &v);
	}

	ComboListCall list = { menu_contents, user, self.height_ > 0 ? self.height_ : spacing.combo_height, self.popup_style_ };
	UiCall call = { fn (Ui* ui, void* data) {
		ComboListCall* l = data;
		l.popup_style.apply(&ui.style);
		ui.set_min_width(ui.available_width());
		scroll_area::vertical().max_height(l.max_height).show(ui, fn (Ui* ui, void* data) {
			ComboListCall* l = data;
			ui.style.wrap_mode = EXTEND;
			ui.style.has_wrap_mode = true;
			l.add_contents(ui, l.user);
		}, l);
	}, &list, r.rect.width(), true };
	Response? shown = show_popup_at(ctx, popup_id, r.rect.left_bottom() + (Vec2){ 0, 2 }, &r, &call, self.has_close_behavior ? self.close_behavior_ : CLOSE_ON_CLICK);
	// Rust: the popup of a combo box is a list box (its area's Ui has the popup's id).
	if (@ok(shown))
	{
		if (AccessKitNode* node = ctx.accesskit_node_builder(popup_id)) node.set_role(LIST_BOX);
	}
	return r;
}

struct ComboListCall @private
{
	UiFn add_contents;
	void* user;
	float max_height;
	StyleModifier popup_style;
}

module egui::combo_box;
import egui, emath, epaint;

<* Label shown next to the combo box (to its right). The label is used as the id salt. Rust: `ComboBox::from_label`. *>
fn ComboBox from_label(String label) => { .id = id::new(label), .label = rich_text::new(label) };
<* A combo box without a label. Rust: `ComboBox::from_id_salt`. *>
fn ComboBox from_id_salt(String salt) => { .id = id::new(salt), .label = rich_text::new("") };
<* Create new `ComboBox` with id salt and a separate label. Rust: `ComboBox::new`. *>
fn ComboBox new(String id_salt, String label) => { .id = id::new(id_salt), .label = rich_text::new(label) };

<* Check if the `ComboBox` with the given id (`id::new(id_salt)`) has its popup menu currently opened. Rust: `ComboBox::is_open`. *>
fn bool is_open(Context* ctx, Id id) => ctx.memory().is_popup_open(id.with("__popup"));

<* The default icon: a down-pointing triangle. Rust: `combo_box::paint_default_icon` (private in Rust). *>
fn void paint_default_icon(Painter* painter, Rect rect, WidgetVisuals* visuals)
{
	Rect r = rect::from_center_size(rect.center(), { rect.width() * 0.7f, rect.height() * 0.45f });
	painter.add(shape::rotated_triangle(r, 0.0f, visuals.fg_stroke.color, painter.ctx.frame_alloc));
}
