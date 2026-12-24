<*
 Widgets are pieces of GUI such as `Label`, `Button`, `Slider` etc.

 Basic widgets (egui/src/widgets/*.rs). Each widget is a struct with builder methods and
 implements the Widget interface:

   ui.add(&&button::new("Save").small());
   if (button::new("Ok").min_size({ 60, 0 }).ui(ui).clicked()) { ... }

 Constructors taking Rust's `impl IntoAtoms` / `impl Into<WidgetText>` are macros accepting any number of atoms
 (strings, `RichText`, `WidgetText`, `Image`, `Atom`, ... see atomics.c3).
 The Image widget is in image.c3, text types in widget_text.c3, widget styles in widget_style.c3.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

// ---------------------------------------------------------------------------
// widgets/mod.rs

<*
 A widget as a function. Rust: `egui::widgets::BoxedWidget` (a boxed `FnOnce(&mut Ui) -> Response`).
 A dynamically dispatched `Widget`: see `BoxedWidget`, which implements `Widget`.
*>
alias BoxedWidgetFn = fn Response(Ui* ui, void* user);

<* A dynamically dispatched `Widget`: a widget as a function and its user data. Rust: `egui::widgets::BoxedWidget`. *>
struct BoxedWidget (Widget)
{
	BoxedWidgetFn f;
	void* user;
}

<* Call the function. Rust: `impl Widget for F where F: FnOnce(&mut Ui) -> Response`. *>
fn Response BoxedWidget.ui(&self, Ui* ui) @dynamic => self.f(ui, self.user);

<*
 A widget whose state is stored in `Memory`. Rust: `egui::WidgetWithState` (the associated `State` type is up to the implementor).
 Helper so that you can do e.g. `TextEdit::State::load`.
*>
interface WidgetWithState
{
}

<* Constructors of `BoxedWidget`. *>
module egui::boxed_widget;
import egui, emath, ecolor, epaint;
<* Rust: `Widget::boxed` for closures. *>
fn BoxedWidget new(BoxedWidgetFn f, void* user = null) => { f, user };

module egui;
import emath, ecolor, epaint, std::math @norecurse;

<*
 Show a button to reset a value to its default.
 The button is only enabled if the value does not already have its original value.

 The `text` could be something like "Reset foo".

 The default is `T`'s default value (`$Type{}` here).
 Rust: `egui::reset_button`.
*>
macro void reset_button(Ui* ui, value, String text)
{
	var $Type = $Typeof(*value);
	reset_button_with(ui, value, text, ($Type){});
}

<*
 Show a button to reset a value to its default (`reset_value`).
 The button is only enabled if the value does not already have its original value.

 The `text` could be something like "Reset foo".

 Rust: `egui::reset_button_with`.
*>
macro void reset_button_with(Ui* ui, value, String text, reset_value)
{
	$Typeof(*value) reset = reset_value;
	bool differs;
	$if $defined(*value == reset):
		differs = *value != reset;
	$else
		differs = !mem::equals(value, &reset, $Typeof(*value)::size);
	$endif
	Button b = button::new(text);
	if (ui.add_enabled(differs, &b).clicked()) *value = reset;
}

<*
 Show a row of buttons for changing the theme of the whole app.

 There is one button for each `ThemePreference`: dark mode, light mode, and following the system theme.
 The button of the current preference is highlighted.
 Each button is a small icon, so this fits in a top bar.

 Rust: `egui::global_theme_preference_buttons`.
*>
fn void global_theme_preference_buttons(Ui* ui)
{
	ThemePreference theme_preference = ui.ctx.options().theme_preference;
	theme_preference.buttons(ui);
	ui.ctx.set_theme(theme_preference);
}

// ---------------------------------------------------------------------------
// Label

<*
 Static text. Rust: `egui::Label`.

 Usually it is more convenient to use `Ui.label`.

   ui.label("Equivalent");
   ui.add(&&label::new("Equivalent"));
   ui.add(&&label::new("With Options").truncate());

 For full control of the text you can use a `LayoutJob*` as argument to `label::new`.
*>
struct Label (Widget)
{
	WidgetText text_;               // the text
	bool has_wrap_mode;             // is `wrap_mode_` set
	TextWrapMode wrap_mode_;        // default `ui.wrap_mode()`
	bool has_wrap;                  // legacy port field: is `wrap_` set (used if `wrap_mode_` is not)
	bool wrap_;                     // legacy port field: true WRAP, false EXTEND
	Sense sense_;                   // what it reacts to (default hover)
	bool has_selectable;            // is `selectable_` set
	bool selectable_;               // default `interaction.selectable_labels`
	bool has_halign;                // is `halign_` set
	Align halign_;                  // default the layout's horizontal placement
	bool show_tooltip_when_elided_; // show the full text on hover when truncated (default true)
	WidgetKind style_kind_;         // styling framework: the kind it is styled as (ANY: label)
}

<* The text. Rust: `Label::text`. *>
fn String Label.text(&self) => self.text_.text();
<*
 Set the wrap mode for the text. Rust: `Label::wrap_mode`.

 By default, `Ui.wrap_mode` will be used, which can be overridden with `Style.wrap_mode`.

 Note that any `\n` in the text will always produce a new line.
*>
fn Label Label.wrap_mode(self, TextWrapMode wrap_mode) { self.has_wrap_mode = true; self.wrap_mode_ = wrap_mode; return self; }
<* Set `Label.wrap_mode` to `WRAP`, i.e. wrap at the available width (`w` false: extend, a port extension). Rust: `Label::wrap`. *>
fn Label Label.wrap(self, bool w = true) => self.wrap_mode(w ? WRAP : EXTEND);
<* Set `Label.wrap_mode` to `TRUNCATE`: elide text that does not fit on one row. Rust: `Label::truncate`. *>
fn Label Label.truncate(self) => self.wrap_mode(TRUNCATE);
<* Set `Label.wrap_mode` to `EXTEND`, disabling wrapping and truncating, and instead expanding the parent `Ui`. Rust: `Label::extend`. *>
fn Label Label.extend(self) => self.wrap_mode(EXTEND);
<* Sets the horizontal alignment of the Label to the given `Align` value. Rust: `Label::halign`. *>
fn Label Label.halign(self, Align align) { self.has_halign = true; self.halign_ = align; return self; }
<* Styling framework: style the label as `kind` (a sub-kind of `label`, e.g. `menu_heading`) instead of `label`. *>
fn Label Label.style_kind(self, WidgetKind kind) { self.style_kind_ = kind; return self; }
<*
 Can the user select the text with the mouse? Rust: `Label::selectable`.

 Overrides `Interaction.selectable_labels`.
*>
fn Label Label.selectable(self, bool selectable) { self.has_selectable = true; self.selectable_ = selectable; return self; }
<*
 Make the label respond to clicks and/or drags. Rust: `Label::sense`.

 By default, a label is inert and does not respond to click or drags.
 By calling this you can turn the label into a button of sorts.
 This will also give the label the hover-effect of a button, but without the frame.
*>
fn Label Label.sense(self, Sense s) { self.sense_ = s; return self; }
<* Show the full text when hovered, if the text was elided. By default, this is true. Rust: `Label::show_tooltip_when_elided`. *>
fn Label Label.show_tooltip_when_elided(self, bool show) { self.show_tooltip_when_elided_ = show; return self; }
<* Text color (port shortcut for `RichText::color`). *>
fn Label Label.color(self, Color32 c) { self.text_ = self.text_.color(c); return self; }
<* Text style (port shortcut for `RichText::text_style`). *>
fn Label Label.text_style(self, TextStyle ts) { self.text_ = self.text_.text_style(ts); return self; }
<* Extra contrast (port shortcut for `RichText::strong`). *>
fn Label Label.strong(self) { self.text_ = self.text_.strong(); return self; }
<* Faded (port shortcut for `RichText::weak`). *>
fn Label Label.weak(self) { self.text_ = self.text_.weak(); return self; }
<* Code look (port shortcut for `RichText::code`). *>
fn Label Label.code(self) { self.text_ = self.text_.code(); return self; }
<* Slanted (port shortcut for `RichText::italics`). *>
fn Label Label.italics(self) { self.text_ = self.text_.italics(); return self; }
<* Underlined (port shortcut for `RichText::underline`). *>
fn Label Label.underline(self) { self.text_ = self.text_.underline(); return self; }
<* Font size (port shortcut for `RichText::size`). *>
fn Label Label.size(self, float s) { self.text_ = self.text_.size(s); return self; }

<* The position of a galley laid out with `halign` in `rect`. *>
fn Pos2 label_galley_pos(Galley* galley, Rect rect) @private
{
	switch (galley.job.halign)
	{
		case MIN: return rect.left_top();
		case CENTER: return rect.center_top();
		case MAX: return rect.right_top();
	}
}

<*
 Do layout and position the galley in the ui, without painting it or adding widget info.
 Writes where to paint the galley and the galley. Rust: `Label::layout_in_ui`
 (which returns the three as a tuple).
*>
fn Response Label.layout_in_ui(&self, Ui* ui, Pos2* galley_pos_out, Galley** galley_out)
{
	bool selectable = self.has_selectable ? self.selectable_ : ui.style.interaction.selectable_labels;
	Sense sense = self.sense_;
	if (selectable)
	{
		// On touch screens (e.g. mobile in `eframe` web), should
		// dragging select text, or scroll the enclosing `ScrollArea` (if any)?
		// Since currently copying selected text in not supported on `eframe` web,
		// we prioritize touch-scrolling:
		bool allow_drag_to_select = !ui.input().has_touch_screen();
		Sense select_sense = allow_drag_to_select ? SENSE_CLICK_AND_DRAG : SENSE_CLICK;
		select_sense.focusable = false; // Don't move focus to labels with TAB key.
		sense = sense.union_(select_sense);
	}
	if (self.text_.kind == GALLEY)
	{
		Galley* galley = self.text_.galley_;
		Rect rect;
		Response response = ui.allocate_exact_size(galley.size(), sense, &rect);
		*galley_pos_out = label_galley_pos(galley, rect);
		*galley_out = galley;
		return response;
	}
	Align valign = ui.text_valign();
	LayoutJob layout_job = self.text_.into_layout_job(ui.ctx.frame_alloc, &ui.style, font_selection::default_(), valign);
	float available_width = ui.available_width();
	TextWrapMode wrap_mode = self.has_wrap_mode ? self.wrap_mode_ : self.has_wrap ? (self.wrap_ ? WRAP : EXTEND) : ui.wrap_mode();
	Layout* layout = &ui.placer.layout;
	if (wrap_mode == WRAP && layout.main_dir == LEFT_TO_RIGHT && layout.main_wrap && math::is_finite(available_width) && !ui.is_grid())
	{
		// Continue on the current row and wrap onto the next rows of the wrapping layout.
		Rect cursor = ui.cursor();
		float first_row_indentation = available_width - ui.available_size_before_wrap().x;
		layout_job.wrap.max_width = available_width;
		layout_job.first_row_min_height = cursor.height();
		layout_job.halign = MIN;
		layout_job.justify = false;
		if (layout_job.sections.len() > 0) layout_job.sections[0].leading_space = first_row_indentation;
		Galley* galley = ui.ctx.layout_job(layout_job);
		Pos2 pos = { ui.max_rect().min.x, ui.cursor().min.y };
		Response response = ui.allocate_rect(galley.rows[0].rect_without_leading_space().translate(pos.to_vec2()), sense);
		for (sz i = 1; i < galley.rows.len(); i++)
		{
			response = response.union_(ui.allocate_rect(galley.rows[i].rect().translate(pos.to_vec2()), sense));
		}
		*galley_pos_out = pos;
		*galley_out = galley;
		return response;
	}
	switch (wrap_mode)
	{
		case EXTEND:
			layout_job.wrap.max_width = float::inf;
		case WRAP:
			layout_job.wrap.max_width = available_width;
		case TRUNCATE:
			layout_job.wrap.max_width = available_width;
			layout_job.wrap.max_rows = 1;
			layout_job.wrap.break_anywhere = true;
	}
	if (ui.is_grid())
	{
		layout_job.halign = MIN;
		layout_job.justify = false;
	}
	else
	{
		layout_job.halign = self.has_halign ? self.halign_ : layout.horizontal_placement();
		layout_job.justify = layout.horizontal_justify();
	}
	Galley* galley = ui.ctx.layout_job(layout_job);
	Rect rect;
	Response response = ui.allocate_exact_size(galley.size(), sense, &rect);
	*galley_pos_out = label_galley_pos(galley, rect);
	*galley_out = galley;
	return response;
}

<* Lay out and paint the label. *>
fn Response Label.ui(&self, Ui* ui) @dynamic
{
	// Interactive = the uses asked to sense interaction.
	// We DON'T want to have the color respond just because the text is selectable;
	// the cursor is enough to communicate that.
	bool interactive = self.sense_ != SENSE_HOVER;
	Pos2 galley_pos;
	Galley* galley;
	Response response;
	WidgetKind style_kind = self.style_kind_ == ANY ? LABEL : self.style_kind_;
	if (StyleProps* sp = ui.style_props(style_kind))
	{
		// Styling framework: font size, family and letter spacing of the text.
		Label styled = *self;
		sp.apply_to_widget_text(&styled.text_);
		// A stylesheet `color` replaces the strong / weak default colors (a heading is strong), so the text takes the
		// styled color painted below; a color set on the text itself still wins.
		if (sp.has(COLOR) && !styled.text_.has_text_color)
		{
			if (styled.text_.kind == TEXT) styled.text_.kind = RICH_TEXT;
			styled.text_.strong_ = false;
			styled.text_.weak_ = false;
		}
		response = styled.layout_in_ui(ui, &galley_pos, &galley);
	}
	else
	{
		response = self.layout_in_ui(ui, &galley_pos, &galley);
	}
	response.widget_info_of(widget_info::labeled(LABEL, ui.is_enabled(), galley.text()));
	if (ui.is_rect_visible(response.rect))
	{
		if (self.show_tooltip_when_elided_ && galley.elided) response = response.on_hover_text(galley.job.text);
		Color32 response_color = interactive ? ui.style.interact(&response).text_color() : ui.style.visuals.text_color();
		response_color = ui.style_text_widget(style_kind, &response, response_color);
		Stroke underline = response.has_focus() || response.highlighted() ? (Stroke){ 1.0f, response_color } : epaint::STROKE_NONE;
		bool selectable = self.has_selectable ? self.selectable_ : ui.style.interaction.selectable_labels;
		if (selectable)
		{
			label_selection_state::label_text_selection(ui, &response, galley_pos, galley, response_color, underline);
		}
		else
		{
			ui.painter.add(shape::from(text_shape::new(galley_pos, galley, response_color).with_underline(underline)));
		}
	}
	return response;
}

module egui::label;
import egui, emath, ecolor, epaint;
<* A label of any text (`String`, `RichText`, `WidgetText`, `LayoutJob*`, `Galley*`). Rust: `Label::new`. *>
macro Label new(text) => from_rich(widget_text::from(text));
<* A label with styled text. Rust: `Label::new(widget_text)`. *>
fn Label from_rich(WidgetText text) => { .text_ = text, .sense_ = egui::SENSE_HOVER, .show_tooltip_when_elided_ = true };

// ---------------------------------------------------------------------------
// Button

module egui;
import emath, ecolor, epaint, std::math @norecurse;

<*
 Clickable button with text (and any other atoms: images, ...). Rust: `egui::Button`.

 See also `Ui.button`.

   if (ui.add(&&button::new("Click me")).clicked()) { do_stuff(); }

   // A greyed-out and non-interactive button:
   if (ui.add_enabled(false, &&button::new("Can't click this")).clicked()) { unreachable(); }
*>
struct Button (Widget)
{
	WidgetAtom layout;          // the atoms and their layout
	bool has_fill;              // is `fill_` set
	Color32 fill_;              // background color
	bool has_stroke;            // is `stroke_` set
	Stroke stroke_;             // border
	Vec2 min_size_;             // smallest size
	bool has_corner_radius;     // is `corner_radius_` set
	CornerRadius corner_radius_; // rounding
	bool has_selected;          // is `selected_` set
	bool selected_;             // shown as selected
	bool limit_image_size;      // images at most as high as the font
	Classes classes_;           // style classes (`button::CLASS_*`)
	WidgetKind style_kind_;     // styling framework: the kind it is styled as (ANY: button, or selectable)
}

<*
 Set the wrap mode for the text. Rust: `Button::wrap_mode`.

 By default, `Ui.wrap_mode` will be used, which can be overridden with `Style.wrap_mode`.

 Note that any `\n` in the text will always produce a new line.
*>
fn Button Button.wrap_mode(self, TextWrapMode wrap_mode) { self.layout = self.layout.wrap_mode(wrap_mode); return self; }
<* Set `Button.wrap_mode` to `WRAP`. Rust: `Button::wrap`. *>
fn Button Button.wrap(self) => self.wrap_mode(WRAP);
<* Set `Button.wrap_mode` to `TRUNCATE`: elide the text if needed. Rust: `Button::truncate`. *>
fn Button Button.truncate(self) => self.wrap_mode(TRUNCATE);
<*
 Override background fill color. Note that this will override any on-hover effects.
 Calling this will also turn on the frame. Rust: `Button::fill`.
*>
fn Button Button.fill(self, Color32 c) { self.has_fill = true; self.fill_ = c; return self.frame(true); }
<*
 Override button stroke. Note that this will override any on-hover effects.
 Calling this will also turn on the frame. Rust: `Button::stroke`.
*>
fn Button Button.stroke(self, Stroke s) { self.has_stroke = true; self.stroke_ = s; return self.frame(true); }
<*
 Make this a small button, suitable for embedding into text. Rust: `Button::small`.

 This adds the built-in `button::CLASS_SMALL`, which with the default style removes the top and bottom margin.
*>
fn Button Button.small(self) => self.with_class(button::CLASS_SMALL);
<*
 Turn the frame on or off. Rust: `Button::frame`.

 This adds either the built-in `button::CLASS_FRAME` or `button::CLASS_NO_FRAME` class.
 With the default style, the latter removes the fill, the stroke and the margin.

 Default: `ui.visuals().button_frame`.
*>
fn Button Button.frame(self, bool f)
{
	self.classes_.set_class(button::CLASS_FRAME, f);
	self.classes_.set_class(button::CLASS_NO_FRAME, !f);
	return self;
}
<*
 If `false`, the button will not have a frame when inactive. Rust: `Button::frame_when_inactive`.

 This adds the built-in `button::CLASS_HIDE_FRAME_WHEN_INACTIVE`, which with the default style removes the fill
 and the stroke, but keeps the margin, so the button does not change size once the user interacts with it.

 Default: `true`.

 Note: When `Button.frame` (or `ui.visuals().button_frame`) is `false`, this setting has no effect.
*>
fn Button Button.frame_when_inactive(self, bool frame_when_inactive)
{
	self.classes_.set_class(button::CLASS_HIDE_FRAME_WHEN_INACTIVE, !frame_when_inactive);
	return self;
}
<* By default, buttons senses clicks. Change this to a drag-button with `SENSE_DRAG`. Rust: `Button::sense`. *>
fn Button Button.sense(self, Sense s) { self.layout = self.layout.sense(s); return self; }
<* Set the minimum size of the button. Rust: `Button::min_size`. *>
fn Button Button.min_size(self, Vec2 s) { self.min_size_ = s; return self; }
<* Set the rounding of the button. Rust: `Button::corner_radius`. *>
fn Button Button.corner_radius(self, CornerRadius cr) { self.has_corner_radius = true; self.corner_radius_ = cr; return self; }
<*
 If true, use the widget text color as the fallback tint for images. Rust: `Button::image_tint_follows_text_color`.

 This makes sense for monochrome images that should have the same color as the text.
 It also makes the image color depend on hover state.
 A non-white tint set on an image takes precedence over this fallback; `color32::WHITE` means untinted.

 Default: `false`.
*>
fn Button Button.image_tint_follows_text_color(self, bool follows)
{
	self.classes_.set_class(button::CLASS_IMAGE_TINT_FOLLOWS_TEXT_COLOR, follows);
	return self;
}
<*
 If `true`, mark this button as "selected". Rust: `Button::selected`.

 Calling this method opts the button into toggle semantics. When selected, `button::CLASS_SELECTED` is added.
 You should prefer calling this over just adding `button::CLASS_SELECTED` manually.
*>
fn Button Button.selected(self, bool s)
{
	self.has_selected = true;
	self.selected_ = s;
	self.classes_.set_class(button::CLASS_SELECTED, s);
	return self;
}
<* Set the gap between atoms. Rust: `Button::gap`. *>
fn Button Button.gap(self, float gap) { self.layout = self.layout.gap(gap); return self; }
<* Output the button's `Atoms`. This includes any images you have on the button. Rust: `Button::atoms`. *>
fn Atoms* Button.atoms(&self) => &self.layout.container.atoms;
<* Color of all texts (port shortcut for `RichText::color`). *>
fn Button Button.text_color(self, Color32 c)
{
	foreach (t : self.layout.container.atoms.iter_texts_mut()) *t = t.color(c);
	return self;
}
<* Add a style class. Rust: `HasClasses::with_class`. *>
fn Button Button.with_class(self, ClassName class) { self.classes_.add_class(class); return self; }
<* Add or remove a style class. Rust: `HasClasses::set_class`. *>
fn Button Button.set_class(self, ClassName class, bool present) { self.classes_.set_class(class, present); return self; }
<* Does it have this style class? Rust: `HasClasses::has_class`. *>
fn bool Button.has_class(&self, String class) => self.classes_.has_class(class);
<* The style classes. Rust: `HasClasses::classes`. *>
fn Classes* Button.classes(&self) => &self.classes_;

<*
 Show some text on the right side of the button, in weak color (after a growing space).

 Designed for menu buttons, for setting a keyboard shortcut text (e.g. `Ctrl+S`).
 The text can be created with `Context.format_shortcut`.

 See also `Button.right_text`.

 Rust: `Button::shortcut_text`.
*>
macro Button Button.shortcut_text(self, ...)
{
	Atoms atoms = atoms::new(...$vaarg);
	self.layout.container.atoms.push_right(atom::grow());
	foreach (a : atoms.as_slice())
	{
		if (a.kind.tag == TEXT) a.kind.text = a.kind.text.weak();
		self.layout.container.atoms.push_right(a);
	}
	return self;
}
<* Show some text on the left side of the button (atoms followed by a growing space). Rust: `Button::left_text`. *>
macro Button Button.left_text(self, ...)
{
	Atoms atoms = atoms::new(...$vaarg);
	self.layout.container.atoms.push_left(atom::grow());
	foreach (a : atoms.as_slice()) self.layout.container.atoms.push_left(a);
	return self;
}
<* Show some text on the right side of the button (atoms after a growing space). Rust: `Button::right_text`. *>
macro Button Button.right_text(self, ...)
{
	Atoms atoms = atoms::new(...$vaarg);
	self.layout.container.atoms.push_right(atom::grow());
	self.layout.container.atoms.extend_right(atoms);
	return self;
}

<*
 Styling framework: the kind the button is styled as: the one set with `Button.style_kind`, else `selectable`
 for a selectable button, `menu_item` in a menu, `image_button` with an image, else `button` (only looked up when
 a stylesheet is installed).
*>
fn WidgetKind Button.resolved_style_kind(&self, Ui* ui)
{
	if (self.style_kind_ != ANY) return self.style_kind_;
	if (self.has_selected) return SELECTABLE;
	if (!ui.ctx.has_style_sheet()) return BUTTON;
	if (egui::is_in_menu(ui)) return MENU_ITEM;
	foreach (a : self.layout.container.atoms.as_slice())
	{
		if (a.kind.tag == IMAGE) return IMAGE_BUTTON;
	}
	return BUTTON;
}

<* The style with the button's fill, stroke and corner radius overrides. *>
fn AtomLayoutStyle Button.override_style(&self, AtomLayoutStyle style) @private
{
	if (self.has_stroke) style.frame.stroke_ = self.stroke_;
	if (self.has_fill) style.frame.fill_ = self.fill_;
	if (self.has_corner_radius) style.frame.corner_radius_ = self.corner_radius_;
	return style;
}

<*
 Show the button and return a `WidgetAtomResponse` for painting custom contents; it has the rects of atoms
 with an id. Rust: `Button::atom_ui`.
 The style comes from the Context's style provider (`Context.get_widget_style`), computed for the interaction state
 of this frame (Rust uses the state of the previous frame).
*>
fn WidgetAtomResponse Button.atom_ui(&self, Ui* ui)
{
	WidgetAtom layout = self.layout;
	if (self.limit_image_size)
	{
		foreach (&a : layout.container.atoms.as_slice())
		{
			if (a.kind.tag == IMAGE) *a = a.atom_max_height_font_size(ui);
		}
	}
	StyleArgs args = { self.classes_.as_slice(), INACTIVE, ui.stack(), &ui.style, ui.ctx };
	AtomLayoutStyle style = self.override_style(ui.ctx.get_widget_style(ButtonStyle, &args).atom_layout);
	// Styling framework (null without a stylesheet): padding, sizes, alignment and fonts before layout.
	WidgetKind style_kind = self.resolved_style_kind(ui);
	StyleStates style_extra = { .selected = self.has_selected && self.selected_ };
	if (StyleProps* sp = ui.style_props(style_kind, self.classes_.as_slice(), style_extra))
	{
		sp.apply_to_atom_layout(&style);
		sp.apply_to_atoms(&layout.container.atoms);
		layout.container.max_size_ = math::min(layout.container.max_size_, sp.max_size());
	}
	Vec2 min_size = math::max(self.min_size_, style.min_size);
	style.image_tint = color32::WHITE; // applied below, once the state is known
	AllocatedWidgetAtom prepared = style.apply(layout).min_size(min_size).allocate(ui);
	args.state = prepared.response.widget_state();
	AtomLayoutStyle styled = self.override_style(ui.ctx.get_widget_style(ButtonStyle, &args).atom_layout);
	prepared.container.frame = styled.frame;
	prepared.container.fallback_text_color = styled.text_style.color;
	if (ui.is_rect_visible(prepared.response.rect))
	{
		Frame* f = &prepared.container.frame;
		if (ui.style_atom_frame(style_kind, &prepared.response, f, &prepared.container.fallback_text_color, &prepared.container.faux_bold, self.classes_.as_slice(), style_extra))
		{
			if (self.has_fill) f.fill_ = self.fill_;
			if (self.has_stroke) f.stroke_ = self.stroke_;
			styled.text_style.color = prepared.container.fallback_text_color;
		}
	}
	foreach (img : prepared.container.iter_images_mut()) img.image_options_.tint = img.image_options_.tint.mul(styled.image_tint);
	WidgetAtomResponse response = ui.is_rect_visible(prepared.response.rect)
		? prepared.paint(ui)
		: widget_atom_response::empty(prepared.response);
	if (try cursor = ui.style.visuals.interact_cursor())
	{
		if (response.response.hovered()) ui.ctx.set_cursor_icon(cursor);
	}
	if (ui.ctx.wants_widget_info())
	{
		String? text = self.layout.container.atoms.text(ui.frame_mem());
		WidgetInfo info = widget_info::new(BUTTON);
		info.enabled = ui.is_enabled();
		if (try t = text) info = widget_info::labeled(BUTTON, ui.is_enabled(), t);
		if (self.has_selected)
		{
			info.has_selected = true;
			info.selected = self.selected_;
		}
		response.response.widget_info_of(info);
	}
	return response;
}

<* Show the button. *>
fn Response Button.ui(&self, Ui* ui) @dynamic => self.atom_ui(ui).response;

module egui::button;
import egui, emath, ecolor, epaint;

<* Present on a selected button. Rust: `Button::CLASS_SELECTED`. *>
const String CLASS_SELECTED = "egui::selected";
<* Present on a small button. Rust: `Button::CLASS_SMALL`. *>
const String CLASS_SMALL = "egui::small";
<* Present on a button that should have no frame at all. Rust: `Button::CLASS_NO_FRAME`. *>
const String CLASS_NO_FRAME = "egui::no_frame";
<* Present on a button that should have a frame, even when the global default is frameless. Rust: `Button::CLASS_FRAME`. *>
const String CLASS_FRAME = "egui::frame";
<* Present on a button that should have no frame while it is inactive. Rust: `Button::CLASS_HIDE_FRAME_WHEN_INACTIVE`. *>
const String CLASS_HIDE_FRAME_WHEN_INACTIVE = "egui::button::hide_frame_when_inactive";
<* Present when untinted images should follow the button text color. Rust: `Button::CLASS_IMAGE_TINT_FOLLOWS_TEXT_COLOR`. *>
const String CLASS_IMAGE_TINT_FOLLOWS_TEXT_COLOR = "egui::button::image_tint_follows_text_color";

<* A button of any atoms (see atomics.c3). Rust: `Button::new`. *>
macro Button new(...) => from_atoms(atoms::new(...$vaarg));
<* A button of `atoms`. Rust: `Button::new(atoms)`. *>
fn Button from_atoms(Atoms atoms)
	=> { .layout = widget_atom::from_atoms(atoms).sense(egui::SENSE_CLICK).fallback_font(font_selection::from_style(BUTTON)) };
<* A button with styled text. Rust: `Button::new(widget_text)`. *>
fn Button from_rich(WidgetText text) => new(text);
<*
 Show a selectable button: frameless until selected or hovered, like a selectable label. Rust: `Button::selectable`.

 When selected, `CLASS_SELECTED` is added.

 See also `Ui.selectable_value` and `Ui.selectable_label`.
*>
macro Button selectable(bool selected, ...) => new(...$vaarg).selected(selected).frame_when_inactive(selected).frame(true);
<*
 Creates a button with an image (`Image`, `ImageSource` or `TextureHandle*`).
 The size of the image as displayed is defined by the provided size. Rust: `Button::image`.

 Note: In contrast to `button::new`, this limits the image size to the default font height
 (using `Atom.atom_max_height_font_size`).
*>
macro Button image(img) => opt_image_and_text(&&egui::image::from(img), null);
<*
 Creates a button with an image to the left of the text. Rust: `Button::image_and_text`.

 Note: In contrast to `button::new`, this limits the image size to the default font height
 (using `Atom.atom_max_height_font_size`).
*>
macro Button image_and_text(img, text) => opt_image_and_text(&&egui::image::from(img), &&widget_text::from(text));
<*
 Create a button with an optional image and optional text (null: none). Rust: `Button::opt_image_and_text`.

 Note: In contrast to `button::new`, this limits the image size to the default font height
 (using `Atom.atom_max_height_font_size`).
*>
fn Button opt_image_and_text(Image* image, WidgetText* text)
{
	Button button = from_atoms({});
	if (image) button.layout.container.atoms.push_right(atom::from(*image));
	if (text) button.layout.container.atoms.push_right(atom::from(*text));
	button.limit_image_size = true;
	return button;
}

// ---------------------------------------------------------------------------
// Checkbox

module egui;
import emath, ecolor, epaint, std::math @norecurse;

<*
 Boolean on/off control with text label (any atoms). Rust: `egui::Checkbox`.

 Usually you'd use `Ui.checkbox` instead.

   ui.checkbox(&my_bool, "Checked");
   ui.add(&&checkbox::new(&my_bool, "Checked"));
*>
struct Checkbox (Widget)
{
	bool* checked;        // the value, flipped on click
	Atoms atoms_;         // label
	bool indeterminate_;  // show a dash
	Classes classes_;     // style classes
}

<*
 Display an indeterminate state (neither checked nor unchecked): a dash instead of the check mark.
 Rust: `Checkbox::indeterminate`.

 This only affects the checkbox's appearance. It will still toggle its boolean value when clicked.
*>
fn Checkbox Checkbox.indeterminate(self, bool i) { self.indeterminate_ = i; return self; }
<* Output the checkbox's `Atoms`. This includes any images you have on the checkbox. Rust: `Checkbox::atoms`. *>
fn Atoms* Checkbox.atoms(&self) => &self.atoms_;
<* The style classes. Rust: `HasClasses::classes`. *>
fn Classes* Checkbox.classes(&self) => &self.classes_;
<* Add a style class. Rust: `HasClasses::with_class`. *>
fn Checkbox Checkbox.with_class(self, ClassName class) { self.classes_.add_class(class); return self; }

<* The id of the icon atom of checkboxes and radio buttons. *>
fn Id check_icon_id(String name) @private => id::new(name);

<* Show the checkbox; marks changed when toggled. *>
fn Response Checkbox.ui(&self, Ui* ui) @dynamic
{
	StyleArgs args = { self.classes_.as_slice(), INACTIVE, ui.stack(), &ui.style, ui.ctx };
	CheckboxStyle style = ui.ctx.get_widget_style(CheckboxStyle, &args);
	Vec2 min_size = math::max(style.atom_layout.min_size, (Vec2){ 0, style.checkbox_size });
	Vec2 icon_size = vec2::splat(style.checkbox_size);
	icon_size.y = math::max(icon_size.y, min_size.y);
	Id rect_id = check_icon_id("checkbox_icon");
	Atoms atoms = self.atoms_;
	atoms.push_left(atom::custom(rect_id, icon_size));
	WidgetAtom layout = widget_atom::from_atoms(atoms).sense(SENSE_CLICK);
	AllocatedWidgetAtom prepared = style.atom_layout.apply(layout).min_size(min_size).allocate(ui);
	if (prepared.response.clicked())
	{
		*self.checked = !*self.checked;
		prepared.response.mark_changed();
	}
	if (ui.ctx.wants_widget_info())
	{
		String text = self.atoms_.text(ui.frame_mem()) ?? "";
		prepared.response.widget_info_of(self.indeterminate_
			? widget_info::labeled(CHECK_BOX, ui.is_enabled(), text)
			: widget_info::selected(CHECK_BOX, ui.is_enabled(), *self.checked, text));
	}
	if (!ui.is_rect_visible(prepared.response.rect)) return prepared.response;
	args.state = prepared.response.widget_state();
	style = ui.ctx.get_widget_style(CheckboxStyle, &args);
	prepared.container.fallback_text_color = style.atom_layout.text_style.color;
	// Styling framework (null without a stylesheet): the box, the check mark (accent color) and the text color.
	WidgetVisuals box_visuals = {
		.bg_fill = style.checkbox_frame.fill_,
		.weak_bg_fill = style.checkbox_frame.fill_,
		.bg_stroke = style.checkbox_frame.stroke_,
		.corner_radius = style.checkbox_frame.corner_radius_,
		.fg_stroke = { style.check_stroke.width, prepared.container.fallback_text_color },
	};
	WidgetLook* look = ui.style_widget(CHECKBOX, &prepared.response, &box_visuals, self.classes_.as_slice(), { .selected = *self.checked });
	if (look)
	{
		prepared.container.fallback_text_color = box_visuals.fg_stroke.color;
		style.check_stroke = { look.v.stroke_width > 0 ? look.v.stroke_width : style.check_stroke.width, look.accent_color() };
	}
	WidgetAtomResponse response = prepared.paint(ui);
	if (try rect = response.rect(rect_id))
	{
		Rect big_icon_rect = rect::from_center_size({ rect.min.x + style.checkbox_size * 0.5f, rect.center().y }, vec2::splat(style.checkbox_size));
		Rect small_icon_rect = rect::from_center_size(big_icon_rect.center(), vec2::splat(style.check_size));
		Rect box_rect = big_icon_rect.expand((float)style.checkbox_frame.inner_margin_.left);
		if (!ui.paint_styled(look, box_rect))
		{
			ui.painter.rect(box_rect, box_visuals.corner_radius, box_visuals.bg_fill, box_visuals.bg_stroke, INSIDE);
		}
		if (self.indeterminate_)
		{
			ui.painter.hline(small_icon_rect.x_range(), small_icon_rect.center().y, style.check_stroke);
		}
		else if (*self.checked)
		{
			Pos2[3] pts = {
				{ small_icon_rect.min.x, small_icon_rect.center().y },
				{ small_icon_rect.center().x, small_icon_rect.max.y },
				{ small_icon_rect.max.x, small_icon_rect.min.y },
			};
			ui.painter.line(&pts, style.check_stroke);
		}
	}
	return response.response;
}

module egui::checkbox;
import egui, emath, ecolor, epaint;
<* A checkbox for `*checked` with any atoms as label. Rust: `Checkbox::new`. *>
macro Checkbox new(bool* checked, ...) => (Checkbox){ .checked = checked, .atoms_ = atoms::new(...$vaarg) };
<* A checkbox without a label. Rust: `Checkbox::without_text`. *>
fn Checkbox without_text(bool* checked) => { .checked = checked };

// ---------------------------------------------------------------------------
// RadioButton

module egui;
import emath, ecolor, epaint, std::math @norecurse;

<*
 One out of several alternatives, either selected or not. Rust: `egui::RadioButton`.

 Usually you'd use `Ui.radio_value` or `Ui.radio` instead.
*>
struct RadioButton (Widget)
{
	bool checked;  // is this the current choice
	Atoms atoms_;  // label
}

<* Output the `RadioButton`'s `Atoms`. This includes any images you have on the `RadioButton`. Rust: `RadioButton::atoms`. *>
fn Atoms* RadioButton.atoms(&self) => &self.atoms_;

<* Paint the radio button; the caller handles the click. *>
fn Response RadioButton.ui(&self, Ui* ui) @dynamic
{
	Spacing* spacing = &ui.style.spacing;
	float icon_width = spacing.icon_width;
	Vec2 min_size = vec2::splat(spacing.interact_size.y);
	min_size.y = math::max(min_size.y, icon_width);
	Vec2 icon_size = vec2::splat(icon_width);
	icon_size.y = math::max(icon_size.y, min_size.y);
	Id rect_id = check_icon_id("radio_button_icon");
	Atoms atoms = self.atoms_;
	atoms.push_left(atom::custom(rect_id, icon_size));
	AllocatedWidgetAtom prepared = widget_atom::from_atoms(atoms).sense(SENSE_CLICK).min_size(min_size).allocate(ui);
	if (ui.ctx.wants_widget_info())
	{
		String text = self.atoms_.text(ui.frame_mem()) ?? "";
		prepared.response.widget_info_of(widget_info::selected(RADIO_BUTTON, ui.is_enabled(), self.checked, text));
	}
	if (!ui.is_rect_visible(prepared.response.rect)) return prepared.response;
	WidgetVisuals visuals = ui.style.interact(&prepared.response);
	// Styling framework (null without a stylesheet): the circle, the dot (accent color) and the text color.
	WidgetLook* look = ui.style_widget(RADIO, &prepared.response, &visuals, {}, { .selected = self.checked });
	prepared.container.fallback_text_color = visuals.text_color();
	WidgetAtomResponse response = prepared.paint(ui);
	if (try rect = response.rect(rect_id))
	{
		Rect[2] icons = ui.style.spacing.icon_rectangles(rect);
		float radius = icons[1].width() * 0.5f + visuals.expansion;
		Color32 dot = visuals.fg_stroke.color;
		if (look)
		{
			// A circle: every corner radius is half the size.
			look.v.radius = { radius, radius, radius, radius };
			dot = look.accent_color();
		}
		if (!ui.paint_styled(look, rect::from_center_size(icons[1].center(), vec2::splat(radius * 2))))
		{
			ui.painter.circle(icons[1].center(), radius, visuals.bg_fill, visuals.bg_stroke);
		}
		// The fill uses the stroke color on purpose (as Rust).
		if (self.checked) ui.painter.circle_filled(icons[0].center(), icons[0].width() / 3.0f, dot);
	}
	return response.response;
}

module egui::radio_button;
import egui, emath, ecolor, epaint;
<* A radio button with any atoms as label. Rust: `RadioButton::new`. *>
macro RadioButton new(bool checked, ...) => (RadioButton){ .checked = checked, .atoms_ = atoms::new(...$vaarg) };

// ---------------------------------------------------------------------------
// SelectableLabel

module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* Text which can be selected: a `Button::selectable`. Rust: the former `egui::SelectableLabel` (now `Button::selectable`). *>
struct SelectableLabel (Widget)
{
	bool selected;    // highlighted
	WidgetText text;  // label
}

<* Show it; the caller handles the click. *>
fn Response SelectableLabel.ui(&self, Ui* ui) @dynamic => button::selectable(self.selected, self.text).ui(ui);

module egui::selectable_label;
import egui, emath, ecolor, epaint;
<* A selectable label. Rust: the former `SelectableLabel::new(selected, text)`. *>
macro SelectableLabel new(bool selected, text) => (SelectableLabel){ .selected = selected, .text = widget_text::from(text) };

// ---------------------------------------------------------------------------
// Link / Hyperlink

module egui;
import emath, ecolor, epaint, std::math @norecurse;

<*
 Clickable text, that looks like a hyperlink. Rust: `egui::Link`.

 To link to a web page, use `Hyperlink`, `Ui.hyperlink` or `Ui.hyperlink_to`.

 See also `Ui.link`.
*>
struct Link (Widget)
{
	WidgetText text;
}

<* Paint the link; underlined when hovered. *>
fn Response Link.ui(&self, Ui* ui) @dynamic
{
	Label label = label::from_rich(self.text).sense(SENSE_CLICK);
	Pos2 galley_pos;
	Galley* galley;
	Response response = label.layout_in_ui(ui, &galley_pos, &galley);
	response.widget_info_of(widget_info::labeled(LINK, ui.is_enabled(), galley.text()));
	if (ui.is_rect_visible(response.rect))
	{
		Color32 color = ui.style.visuals.hyperlink_color;
		WidgetVisuals visuals = ui.style.interact(&response);
		color = ui.style_text_widget(HYPERLINK, &response, color); // styling framework (unchanged without a stylesheet)
		Stroke underline = response.hovered() || response.has_focus() ? (Stroke){ visuals.fg_stroke.width, color } : epaint::STROKE_NONE;
		ui.painter.add(shape::from(text_shape::new(galley_pos, galley, color).with_underline(underline)));
		if (response.hovered()) ui.ctx.set_cursor_icon(POINTING_HAND);
	}
	return response;
}

<*
 A clickable hyperlink, e.g. to "https://github.com/emilk/egui", opened with the platform's browser.
 Rust: `egui::Hyperlink`.

 See also `Ui.hyperlink` and `Ui.hyperlink_to`.
*>
struct Hyperlink (Widget)
{
	String url;        // address to open
	WidgetText text_;  // shown text
	bool new_tab;      // open in a new tab
}

<* Show this text instead of the url (port shortcut; see `hyperlink::from_label_and_url`). *>
fn Hyperlink Hyperlink.text(self, String text) { self.text_ = widget_text::from_str(text); return self; }
<* Always open this hyperlink in a new browser tab. Rust: `Hyperlink::open_in_new_tab`. *>
fn Hyperlink Hyperlink.open_in_new_tab(self, bool new_tab) { self.new_tab = new_tab; return self; }

<* Show the link and open the url on click (in a new tab with a middle click or a modifier). *>
fn Response Hyperlink.ui(&self, Ui* ui) @dynamic
{
	Link link = { self.text_ };
	Response response = link.ui(ui);
	Modifiers modifiers = ui.ctx.input().modifiers;
	if (response.middle_clicked() || (response.clicked() && (modifiers.command || modifiers.ctrl)))
	{
		ui.ctx.open_url((OpenUrl){ self.url, true });
	}
	else if (response.clicked())
	{
		ui.ctx.open_url((OpenUrl){ self.url, self.new_tab });
	}
	return ui.style.url_in_tooltip ? response.on_hover_text(self.url) : response;
}

module egui::link;
import egui, emath, ecolor, epaint;
<* A link of any text. Rust: `Link::new`. *>
macro Link new(text) => (Link){ widget_text::from(text) };

module egui::hyperlink;
import egui, emath, ecolor, epaint;
<* A hyperlink showing its url. Rust: `Hyperlink::new`. *>
fn Hyperlink new(String url) => { url, widget_text::from_str(url), false };
<* A hyperlink showing `text` (any text). Rust: `Hyperlink::from_label_and_url`. *>
macro Hyperlink from_label_and_url(text, String url) => (Hyperlink){ url, widget_text::from(text), false };

// ---------------------------------------------------------------------------
// Separator

module egui;
import emath, ecolor, epaint, std::math @norecurse;

<*
 A visual separator. A horizontal or vertical line (depending on `Layout`). Rust: `egui::Separator`.

 Usually you'd use the shorter version `Ui.separator`.

   ui.separator();
   // or
   ui.add(&&separator::new());
*>
struct Separator (Widget)
{
	bool has_spacing;         // is `spacing_` set
	float spacing_;           // space taken across the line (default from the style: 6)
	float grow_;              // extra length on both ends (negative: shorter)
	bool has_direction;       // is the direction forced
	bool is_horizontal_line;  // forced direction
	Classes classes_;         // style classes
}

<*
 How much space we take up. The line is painted in the middle of this. Rust: `Separator::spacing`.

 In a vertical layout, with a horizontal Separator, this is the height of the separator widget.

 In a horizontal layout, with a vertical Separator, this is the width of the separator widget.
*>
fn Separator Separator.spacing(self, float s) { self.has_spacing = true; self.spacing_ = s; return self; }
<*
 Explicitly ask for a horizontal line. Rust: `Separator::horizontal`.

 By default you will get a horizontal line in vertical layouts, and a vertical line in horizontal layouts.
*>
fn Separator Separator.horizontal(self) { self.has_direction = true; self.is_horizontal_line = true; return self; }
<*
 Explicitly ask for a vertical line. Rust: `Separator::vertical`.

 By default you will get a horizontal line in vertical layouts, and a vertical line in horizontal layouts.
*>
fn Separator Separator.vertical(self) { self.has_direction = true; self.is_horizontal_line = false; return self; }
<*
 Extend each end of the separator line by this much. Rust: `Separator::grow`.

 The default is to take up the available width/height of the parent.

 This will make the line extend outside the parent ui.
*>
fn Separator Separator.grow(self, float extra) { self.grow_ += extra; return self; }
<*
 Contract each end of the separator line by this much. Rust: `Separator::shrink`.

 The default is to take up the available width/height of the parent.

 This effectively adds margins to the line.
*>
fn Separator Separator.shrink(self, float shrink) { self.grow_ -= shrink; return self; }
<* The style classes. Rust: `HasClasses::classes`. *>
fn Classes* Separator.classes(&self) => &self.classes_;

<* Paint the line, by default across the layout direction. *>
fn Response Separator.ui(&self, Ui* ui) @dynamic
{
	StyleArgs args = { self.classes_.as_slice(), NONINTERACTIVE, ui.stack(), &ui.style, ui.ctx };
	SeparatorStyle style = ui.ctx.get_widget_style(SeparatorStyle, &args);
	float spacing = self.has_spacing ? self.spacing_ : style.spacing;
	bool horizontal_line = self.has_direction ? self.is_horizontal_line : ui.is_grid() || !ui.placer.layout.is_horizontal();
	Vec2 avail = ui.available_size_before_wrap();
	Vec2 size = horizontal_line ? (Vec2){ avail.x, spacing } : (Vec2){ spacing, avail.y };
	if (!horizontal_line && ui.placer.layout.is_horizontal()) size.y = math::min(size.y, ui.style.spacing.interact_size.y);
	Response response = ui.allocate_at_least(size, SENSE_HOVER);
	Rect rect = response.rect;
	if (ui.is_rect_visible(rect))
	{
		if (StyleProps* sp = ui.style_props(SEPARATOR, self.classes_.as_slice()))
		{
			// Styling framework: the line is the top border (`border-top`, `border-color`, `opacity`).
			if (sp.has(BORDER_TOP_WIDTH)) style.stroke.width = sp.border_width[0];
			if (sp.has(BORDER_TOP_COLOR)) style.stroke.color = sp.border_color[0];
			if (sp.has(OPACITY)) style.stroke.color = style.stroke.color.gamma_multiply(sp.opacity);
		}
		if (horizontal_line)
		{
			ui.painter.hline({ rect.min.x - self.grow_, rect.max.x + self.grow_ }, rect.center().y, style.stroke);
		}
		else
		{
			ui.painter.vline(rect.center().x, { rect.min.y - self.grow_, rect.max.y + self.grow_ }, style.stroke);
		}
	}
	return response;
}

module egui::separator;
import egui, emath, ecolor, epaint;
<* A separator. Rust: `Separator::default()`. *>
fn Separator new() => {};
<* Rust: `Separator::default`. *>
fn Separator default_() => {};

// ---------------------------------------------------------------------------
// Spinner

module egui;
import emath, ecolor, epaint, std::math @norecurse;

<*
 A spinner widget used to indicate loading. Rust: `egui::Spinner`.

 See also `ProgressBar`.
*>
struct Spinner (Widget)
{
	float size_;     // diameter (0 = interact height)
	bool has_color;  // is `color_` set
	Color32 color_;  // default `visuals.strong_text_color()`
}

<*
 Sets the spinner's size. The size sets both the height and width, as the spinner is always square.
 If the size isn't set explicitly, the active style's `interact_size` is used. Rust: `Spinner::size`.
*>
fn Spinner Spinner.size(self, float s) { self.size_ = s; return self; }
<* Sets the spinner's color. Rust: `Spinner::color`. *>
fn Spinner Spinner.color(self, Color32 c) { self.has_color = true; self.color_ = c; return self; }

<* Paint the spinner in the given rectangle (without allocating) and request a repaint. Rust: `Spinner::paint_at`. *>
fn void Spinner.paint_at(&self, Ui* ui, Rect rect) => self.paint_look_at(ui, rect, null);

<* `paint_at` with the styling framework's look (null: none): its box behind, its `color` and `stroke-width` for the arc. *>
fn void Spinner.paint_look_at(&self, Ui* ui, Rect rect, WidgetLook* look)
{
	if (!ui.is_rect_visible(rect)) return;
	ui.ctx.request_repaint();
	Color32 color = self.has_color ? self.color_ : ui.style.visuals.strong_text_color();
	float width = 3.0f;
	if (look)
	{
		ui.paint_look(look, rect);
		if (!self.has_color && look.props.has(COLOR)) color = look.text_color();
		if (look.props.has(STROKE_WIDTH)) width = look.v.stroke_width;
	}
	float radius = math::min(rect.height(), rect.width()) * 0.5f - 2.0f;
	int n_points = math::clamp((int)math::round(radius), 8, 128);
	double time = ui.ctx.input().time;
	double start_angle = time * math::PI * 2.0;
	double end_angle = start_angle + 240.0 * math::PI / 180.0 * math::sin(time);
	Pos2[128] pts;
	for (int i = 0; i < n_points; i++)
	{
		double angle = start_angle + (end_angle - start_angle) * (double)i / (double)n_points;
		pts[i] = rect.center() + (Vec2){ (float)math::cos(angle), (float)math::sin(angle) } * radius;
	}
	ui.painter.line(pts[:n_points], { width, color });
}

<* Allocate space and paint the spinner. *>
fn Response Spinner.ui(&self, Ui* ui) @dynamic
{
	float size = self.size_ > 0 ? self.size_ : ui.style.spacing.interact_size.y;
	Vec2 size2 = vec2::splat(size);
	// Styling framework (null without a stylesheet): `width` / `height` unless the size was set in code.
	if (self.size_ <= 0)
	{
		if (StyleProps* sp = ui.style_props(SPINNER)) size2 = sp.constrain_size(size2);
	}
	Rect rect;
	Response response = ui.allocate_exact_size(size2, SENSE_HOVER, &rect);
	response.widget_info_of(widget_info::new(PROGRESS_INDICATOR));
	if (AccessKitNode* node = ui.ctx.accesskit_node_builder(response.id)) node.set_busy();
	WidgetVisuals wv = { .fg_stroke = { 3.0f, self.has_color ? self.color_ : ui.style.visuals.strong_text_color() } };
	self.paint_look_at(ui, rect, ui.style_widget(SPINNER, &response, &wv));
	return response;
}

module egui::spinner;
import egui, emath, ecolor, epaint;
<* Create a new spinner that uses the style's `interact_size` unless changed. Rust: `Spinner::new`. *>
fn Spinner new() => {};

// ---------------------------------------------------------------------------
// ProgressBar

module egui;
import emath, ecolor, epaint, std::math @norecurse;

<*
 A simple progress bar. Rust: `egui::ProgressBar`.

 See also `Spinner`.
*>
struct ProgressBar (Widget)
{
	float progress;               // 0..1
	float desired_width_;         // 0 = available width (at least 96)
	float desired_height_;        // 0 = interact height
	bool has_text;                // is `text_` set (Rust: `ProgressBarText::Custom`)
	WidgetText text_;             // text on the bar
	bool show_percentage_;        // show the percentage as text (Rust: `ProgressBarText::Percentage`)
	bool animate_;                // show activity
	bool has_fill;                // is `fill_` set
	Color32 fill_;                // default `selection.bg_fill`
	bool has_corner_radius;       // is `corner_radius_` set
	CornerRadius corner_radius_;  // default: half the height
}

<* The desired width of the bar. Will use all horizontal space if not set. Rust: `ProgressBar::desired_width`. *>
fn ProgressBar ProgressBar.desired_width(self, float w) { self.desired_width_ = w; return self; }
<* The desired height of the bar. Will use the default interaction size if not set. Rust: `ProgressBar::desired_height`. *>
fn ProgressBar ProgressBar.desired_height(self, float h) { self.desired_height_ = h; return self; }
<* A custom text to display on the progress bar. Rust: `ProgressBar::text` (any text: see `progress_bar_text`). *>
fn ProgressBar ProgressBar.text(self, String t) => self.rich_text(widget_text::from_str(t));
<* A custom (styled) text to display on the progress bar. Rust: `ProgressBar::text`. *>
fn ProgressBar ProgressBar.rich_text(self, WidgetText t) { self.has_text = true; self.text_ = t; self.show_percentage_ = false; return self; }
<* Show the progress in percent on the progress bar. Rust: `ProgressBar::show_percentage`. *>
fn ProgressBar ProgressBar.show_percentage(self) { self.show_percentage_ = true; self.has_text = false; return self; }
<*
 Whether to display a loading animation when progress `< 1`.
 Note that this will cause the UI to be redrawn.
 Defaults to `false`. Rust: `ProgressBar::animate`.

 If `ProgressBar.corner_radius` and `ProgressBar.animate` are used simultaneously, the animation is not
 rendered, since it requires a perfect circle to render correctly. However, the UI is still redrawn.
*>
fn ProgressBar ProgressBar.animate(self, bool a = true) { self.animate_ = a; return self; }
<* The fill color of the bar. Rust: `ProgressBar::fill`. *>
fn ProgressBar ProgressBar.fill(self, Color32 c) { self.has_fill = true; self.fill_ = c; return self; }
<*
 Set the rounding of the progress bar. Rust: `ProgressBar::corner_radius`.

 If `ProgressBar.corner_radius` and `ProgressBar.animate` are used simultaneously, the animation is not
 rendered, since it requires a perfect circle to render correctly. However, the UI is still redrawn.
*>
fn ProgressBar ProgressBar.corner_radius(self, CornerRadius cr) { self.has_corner_radius = true; self.corner_radius_ = cr; return self; }

<* Paint the bar. *>
fn Response ProgressBar.ui(&self, Ui* ui) @dynamic
{
	float progress = self.progress;
	bool animate = self.animate_ && progress < 1.0f;
	float width = self.desired_width_ > 0 ? self.desired_width_ : math::max(ui.available_size_before_wrap().x, 96.0f);
	float height = self.desired_height_ > 0 ? self.desired_height_ : ui.style.spacing.interact_size.y;
	Rect outer;
	Response response = ui.allocate_exact_size({ width, height }, SENSE_HOVER, &outer);
	if (ui.ctx.wants_widget_info())
	{
		WidgetInfo info = self.has_text ? widget_info::labeled(PROGRESS_INDICATOR, ui.is_enabled(), self.text_.text()) : widget_info::new(PROGRESS_INDICATOR);
		info.has_value = true;
		info.value = math::floor((double)progress * 100.0);
		response.widget_info_of(info);
	}
	if (!ui.is_rect_visible(response.rect)) return response;
	if (animate) ui.ctx.request_repaint();
	Visuals* v = &ui.style.visuals;
	float half_height = outer.height() * 0.5f;
	CornerRadius cr = self.has_corner_radius ? self.corner_radius_ : corner_radius::from_f32(half_height);
	// Styling framework (null without a stylesheet): the track is the look, the bar the accent color.
	WidgetVisuals track = { .bg_fill = v.extreme_bg_color, .weak_bg_fill = v.extreme_bg_color, .corner_radius = cr, .fg_stroke = { 1.0f, v.selection.stroke.color } };
	WidgetLook* look = ui.style_widget(PROGRESS_BAR, &response, &track);
	if (look) cr = track.corner_radius;
	if (!ui.paint_styled(look, outer)) ui.painter.rect_filled(outer, cr, track.bg_fill);
	float min_width = 2.0f * math::min((float)math::max(cr.sw, cr.nw), half_height);
	float filled_width = math::max(outer.width() * progress, min_width);
	Rect inner = rect::from_min_size(outer.min, { filled_width, outer.height() });
	double time = ui.ctx.input().time;
	float color_factor = animate ? emath::lerp(0.7f, 1.0f, (float)math::abs(math::cos(time))) : 1.0f;
	Color32 fill = self.has_fill ? self.fill_ : look && look.props.has(ACCENT_COLOR) ? look.accent_color() : v.selection.bg_fill;
	ui.painter.rect_filled(inner, cr, (fill.to_rgba() * color_factor).to_color32());
	if (animate && !self.has_corner_radius)
	{
		const int N_POINTS = 20;
		double start_angle = time * math::PI * 2.0;
		double end_angle = start_angle + 240.0 * math::PI / 180.0 * math::sin(time);
		float circle_radius = half_height - 2.0f;
		Pos2[N_POINTS] pts;
		for (int i = 0; i < N_POINTS; i++)
		{
			double angle = start_angle + (end_angle - start_angle) * (double)i / (double)N_POINTS;
			pts[i] = inner.right_center() + (Vec2){ (float)math::cos(angle), (float)math::sin(angle) } * circle_radius + (Vec2){ -half_height, 0 };
		}
		ui.painter.line(&pts, { 2.0f, v.text_color() });
	}
	if (self.has_text || self.show_percentage_)
	{
		WidgetText text = self.has_text ? self.text_
			: widget_text::from_str(string::format(ui.ctx.frame_alloc, "%d%%", (int)(progress * 100.0f)));
		TextWrapMode extend = EXTEND;
		Galley* galley = text.into_galley(ui, &extend, float::inf, font_selection::from_style(BUTTON));
		Pos2 text_pos = outer.left_center() - (Vec2){ 0, galley.size().y * 0.5f } + (Vec2){ ui.style.spacing.item_spacing.x, 0 };
		Color32 text_color = v.has_override_text_color ? v.override_text_color : v.selection.stroke.color;
		if (look && look.props.has(COLOR)) text_color = look.text_color();
		ui.painter.with_clip_rect(outer).galley(text_pos, galley, text_color);
	}
	return response;
}

module egui::progress_bar;
import egui, emath, ecolor, epaint, std::math @norecurse;
<* Progress in the `[0, 1]` range, where `1` means "completed" (values outside are clamped). Rust: `ProgressBar::new`. *>
fn ProgressBar new(float progress) => { .progress = math::clamp(progress, 0.0f, 1.0f) };
