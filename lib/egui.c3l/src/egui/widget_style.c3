<*
 Widget styles (egui/src/widget_style/mod.rs) and egui's default style for them (egui/src/theme/default_style.rs).

 A widget asks for its style with the `StyleArgs` of its state and classes (class names such as
 `button::CLASS_SMALL`); `default_style::button_style(&args)` etc. compute egui's default look from the `Style`.
 Rust's per-context registry of style providers (`Context::add_widget_theme`, `Ui::widget_style`) is not ported:
 widgets call the `default_style::` functions directly.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* A style class name, e.g. `button::CLASS_SMALL` (borrowed). Rust: `egui::class::ClassName`. *>
alias ClassName = String;

<* Maximum number of classes in `Classes`. *>
const CLASSES_CAPACITY = 8;

<* The style classes of a widget, in the order added (inline storage). Rust: `egui::class::Classes`. *>
struct Classes
{
	ClassName[CLASSES_CAPACITY] items;
	usz len;
}

<* The classes as a slice. Rust: `Classes::as_slice`. *>
fn ClassName[] Classes.as_slice(&self) => self.items[:self.len];
<* Is this class present? Rust: `HasClasses::has_class`. *>
fn bool Classes.has_class(&self, String class)
{
	foreach (c : self.as_slice()) if (c == class) return true;
	return false;
}
<* Remove a class. Rust: `HasClasses::remove_class`. *>
fn void Classes.remove_class(&self, String class)
{
	usz n = 0;
	foreach (c : self.as_slice()) if (c != class) self.items[n++] = c;
	self.len = n;
}
<*
 Add a class (moved to the end if present). Rust: `HasClasses::add_class`.
 @require self.len < CLASSES_CAPACITY || self.has_class(class) : "Classes is full"
*>
fn void Classes.add_class(&self, ClassName class)
{
	self.remove_class(class);
	self.items[self.len++] = class;
}
<* Add or remove a class. Rust: `HasClasses::set_class`. *>
fn void Classes.set_class(&self, ClassName class, bool present)
{
	if (present)
	{
		self.add_class(class);
	}
	else
	{
		self.remove_class(class);
	}
}
<* Add a class if `condition`. Rust: `HasClasses::add_class_if`. *>
fn void Classes.add_class_if(&self, ClassName class, bool condition)
{
	if (condition) self.add_class(class);
}

<* Each dedicated style must implement this interface to be used in the theme plugin system (a marker for the style types of widgets). Rust: `egui::widget_style::WidgetStyle`. *>
interface WidgetStyle
{
}

<* General text style: the font and color of a widget's text. Rust: `egui::widget_style::TextVisuals`. *>
struct TextVisuals
{
	<* Font used. *>
	FontId font_id;
	<* Font color. *>
	Color32 color;
}

<* Visual and layout style shared by widgets built from a `WidgetAtom` (how a widget lays out and paints its atoms). Rust: `egui::widget_style::AtomLayoutStyle`. *>
struct AtomLayoutStyle
{
	bool has_align2;        // is `align2` set
	<* Alignment of the atoms within the allocated rectangle. Unset (`has_align2` false) uses the alignment of the surrounding `Ui`. *>
	Align2 align2;          // alignment of the atoms
	<* Minimum size of the atom layout. *>
	Vec2 min_size;          // smallest size
	<* Space between adjacent atoms. *>
	float gap;              // space between atoms
	<* Frame around the atoms. *>
	Frame frame;            // frame around the atoms
	<* Fallback visuals for text atoms. *>
	TextVisuals text_style; // fallback font and text color
	<* Fallback tint for images (multiplied into the tint of every image, so an untinted `color32::WHITE` image gets exactly this tint). *>
	Color32 image_tint;     // multiplied into the tint of every image
}

<*
 Apply this style to a `WidgetAtom` (a widget's atoms). Rust: `AtomLayoutStyle::apply`.

 A per-widget `WidgetAtom.gap` wins over `gap`, so widgets like `DragValue` can pack their atoms tighter than
 the theme does.
*>
fn WidgetAtom AtomLayoutStyle.apply(&self, WidgetAtom layout)
{
	foreach (&a : layout.container.atoms.as_slice())
	{
		if (a.kind.tag == IMAGE) a.kind.image.image_options_.tint = a.kind.image.image_options_.tint.mul(self.image_tint);
	}
	layout = layout.min_size(self.min_size)
		.fallback_gap(self.gap)
		.frame(self.frame)
		.fallback_font(font_selection::from_font_id(self.text_style.font_id))
		.fallback_text_color(self.text_style.color);
	if (self.has_align2) layout = layout.align2(self.align2);
	return layout;
}

<* Dedicated button style. Rust: `egui::widget_style::ButtonStyle`. *>
struct ButtonStyle (WidgetStyle)
{
	AtomLayoutStyle atom_layout;
}

<* Dedicated text edit style. Rust: `egui::widget_style::TextEditStyle`. *>
struct TextEditStyle (WidgetStyle)
{
	<* Style of the field's atom layout. `AtomLayoutStyle.frame` surrounds the text, including its padding, and `AtomLayoutStyle.text_style` is the text being edited. *>
	AtomLayoutStyle atom_layout;
	<* The color of the hint text shown while the buffer is empty. *>
	Color32 hint_text_color;      // color of the hint text
	<* The default color of the prefix and suffix atoms. *>
	Color32 prefix_suffix_color;  // color of prefix and suffix
}

<* Dedicated checkbox style. Rust: `egui::widget_style::CheckboxStyle`. *>
struct CheckboxStyle (WidgetStyle)
{
	<* Style of the checkbox's atom layout. The vertical align of `AtomLayoutStyle.align2` has no effect; the checkbox is always centered. *>
	AtomLayoutStyle atom_layout;
	<* Checkbox size. *>
	float checkbox_size;   // size of the box
	<* Checkmark size. *>
	float check_size;      // size of the check mark
	<* Frame of the checkbox itself. *>
	Frame checkbox_frame;  // look of the box
	<* Checkmark stroke. *>
	Stroke check_stroke;   // the check mark
}

<* Dedicated separator style. Rust: `egui::widget_style::SeparatorStyle`. *>
struct SeparatorStyle (WidgetStyle)
{
	<* How much space is allocated in the layout direction. *>
	float spacing;  // space taken across the line
	<* How to paint it. *>
	Stroke stroke;  // the line
}

<* The different state of a widget can be (its interaction state). The zero value is NONINTERACTIVE (Rust's default is INACTIVE). Rust: `egui::widget_style::WidgetState`. *>
enum WidgetState : char
{
	NONINTERACTIVE,
	INACTIVE,
	HOVERED,
	ACTIVE,
}

<* The widget visuals according to the state. Rust: `Widgets::state`. *>
fn WidgetVisuals* Widgets.state(&self, WidgetState state)
{
	switch (state)
	{
		case NONINTERACTIVE: return &self.noninteractive;
		case INACTIVE: return &self.inactive;
		case HOVERED: return &self.hovered;
		case ACTIVE: return &self.active;
	}
}

<* The interaction state of the widget. Rust: `Response::widget_state`. *>
fn WidgetState Response.widget_state(&self)
{
	if (!self.sense.interactive()) return NONINTERACTIVE;
	if (self.is_pointer_button_down_on() || self.has_focus() || self.clicked()) return ACTIVE;
	if (self.hovered() || self.highlighted()) return HOVERED;
	return INACTIVE;
}

<*
 What a style depends on: the widget's classes and state, the `UiStack` of its Ui, and the style.
 Rust: `egui::widget_style::StyleArgs` (whose `classes` is a `Classes`).
*>
struct StyleArgs
{
	String[] classes;    // class names of the widget
	WidgetState state;   // interaction state
	UiStack* stack;      // the Ui's stack (its parents' classes); may be null outside a Ui
	Style* style;        // the Ui's style
	Context* ctx;        // the context
}

<*
 Does the widget or any of its parents contain this class? See also `Classes.has_class` and `UiStack.has_class`.
 Rust: `StyleArgs::has_class`.
*>
fn bool StyleArgs.has_class(&self, String class)
{
	foreach (c : self.classes) if (c == class) return true;
	return self.stack != null && self.stack.has_class(class);
}

<* Constructors of `TextVisuals` (Rust: `TextVisuals::...`). *>
module egui::text_visuals;
import egui, emath, ecolor, epaint;

<* The style's override font, else `font`, with `color`. Rust: `TextVisuals::new`. *>
fn TextVisuals new(Style* style, FontSelection font, Color32 color)
	=> { style.has_override_font_id ? style.override_font_id : font.resolve(style), color };
<* Font as `new`, color from the widget visuals. Rust: `TextVisuals::from_widget_visuals`. *>
fn TextVisuals from_widget_visuals(Style* style, FontSelection font, WidgetVisuals* widget_visuals)
	=> new(style, font, widget_visuals.text_color());

<* Constructors of `AtomLayoutStyle`. *>
module egui::atom_layout_style;
import egui, emath, ecolor, epaint;
<* Rust: `AtomLayoutStyle::default`. *>
fn AtomLayoutStyle default_() => { .text_style = { font_id::default_(), color32::WHITE }, .image_tint = color32::WHITE };

<* egui's default widget styles. Rust: `egui::theme::DefaultStyle` (its `StyleProvider` impls). *>
module egui::default_style;
import egui, emath, ecolor, epaint, std::math @norecurse;

<* Frame with stroke and expansion applied without moving the contents. Rust: `Frame::apply_stroke_and_expansion_without_layout_shift`. *>
fn Frame apply_stroke_and_expansion(Frame frame, Stroke stroke, float expansion) @private
{
	frame.outer_margin_ = frame.outer_margin_ - margin::from_f32(expansion);
	frame.inner_margin_ = frame.inner_margin_ + margin::from_f32(expansion + frame.stroke_.width - stroke.width);
	frame.stroke_ = stroke;
	return frame;
}

<* The look of a button. Rust: `StyleProvider<ButtonStyle> for DefaultStyle`. *>
fn ButtonStyle button_style(StyleArgs* args)
{
	Style* style = args.style;
	Spacing* spacing = &style.spacing;
	WidgetVisuals widget_visuals = args.has_class(combo_box::CLASS_OPEN) ? style.visuals.widgets.open : *style.visuals.widgets.state(args.state);
	if (args.has_class(button::CLASS_SELECTED))
	{
		widget_visuals.weak_bg_fill = style.visuals.selection.bg_fill;
		widget_visuals.bg_fill = style.visuals.selection.bg_fill;
		widget_visuals.fg_stroke = style.visuals.selection.stroke;
	}
	Margin inner_margin = margin::from_vec2(spacing.button_padding);
	if (args.has_class(button::CLASS_SMALL))
	{
		inner_margin.top = 0;
		inner_margin.bottom = 0;
	}
	Frame painted_frame = { .fill_ = widget_visuals.weak_bg_fill, .corner_radius_ = widget_visuals.corner_radius, .inner_margin_ = inner_margin };
	painted_frame = apply_stroke_and_expansion(painted_frame, widget_visuals.bg_stroke, widget_visuals.expansion);
	bool has_frame = args.has_class(button::CLASS_FRAME) || (!args.has_class(button::CLASS_NO_FRAME) && style.visuals.button_frame);
	Frame frame;
	if (!has_frame)
	{
		frame = {};
	}
	else if (args.has_class(button::CLASS_HIDE_FRAME_WHEN_INACTIVE) && args.state == INACTIVE)
	{
		frame = painted_frame;
		frame.fill_ = color32::TRANSPARENT;
		frame.stroke_.color = color32::TRANSPARENT;
		frame.shadow_ = epaint::SHADOW_NONE;
	}
	else
	{
		frame = painted_frame;
	}
	TextVisuals text_style = text_visuals::from_widget_visuals(style, font_selection::from_style(BODY), &widget_visuals);
	Color32 image_tint = args.has_class(button::CLASS_IMAGE_TINT_FOLLOWS_TEXT_COLOR) ? text_style.color : color32::WHITE;
	return { {
		.min_size = args.has_class(button::CLASS_SMALL) ? vec2::ZERO : (Vec2){ 0, spacing.interact_size.y },
		.gap = spacing.icon_spacing,
		.frame = frame,
		.text_style = text_style,
		.image_tint = image_tint,
	} };
}

<* The look of a text edit. Rust: `StyleProvider<TextEditStyle> for DefaultStyle`. *>
fn TextEditStyle text_edit_style(StyleArgs* args)
{
	Style* style = args.style;
	WidgetVisuals* widget_visuals = style.visuals.widgets.state(args.state);
	bool read_only = args.has_class(CLASS_TEXT_EDIT_READ_ONLY);
	Color32 fill = read_only ? color32::TRANSPARENT : style.visuals.text_edit_bg_color();
	Stroke stroke = read_only ? style.visuals.widgets.inactive.bg_stroke
		: args.state == ACTIVE ? style.visuals.selection.stroke : widget_visuals.bg_stroke;
	TextVisuals text = text_visuals::from_widget_visuals(style, font_selection::from_style(BODY), &style.visuals.widgets.inactive);
	Frame frame = { .fill_ = fill, .corner_radius_ = widget_visuals.corner_radius, .inner_margin_ = margin::from_vec2(style.spacing.button_padding) };
	return {
		.atom_layout = {
			.frame = apply_stroke_and_expansion(frame, stroke, widget_visuals.expansion),
			.min_size = { 0, style.spacing.interact_size.y },
			.gap = style.spacing.icon_spacing,
			.text_style = text,
			.has_align2 = true,
			.align2 = emath::LEFT_TOP,
			.image_tint = color32::WHITE,
		},
		.hint_text_color = style.visuals.weak_text_color(),
		.prefix_suffix_color = style.visuals.text_color(),
	};
}

<* The class of a read-only text edit. Rust: `TextEdit::CLASS_READ_ONLY`. *>
const String CLASS_TEXT_EDIT_READ_ONLY = "egui::text_edit::read_only";

<* The look of a checkbox. Rust: `StyleProvider<CheckboxStyle> for DefaultStyle`. *>
fn CheckboxStyle checkbox_style(StyleArgs* args)
{
	Style* style = args.style;
	Spacing* spacing = &style.spacing;
	WidgetVisuals widget_visuals = *style.visuals.widgets.state(args.state);
	return {
		.atom_layout = {
			.min_size = vec2::splat(spacing.interact_size.y),
			.gap = spacing.icon_spacing,
			.text_style = text_visuals::from_widget_visuals(style, font_selection::from_style(BODY), &widget_visuals),
			.image_tint = color32::WHITE,
		},
		.checkbox_size = spacing.icon_width,
		.check_size = spacing.icon_width_inner,
		.checkbox_frame = {
			.fill_ = widget_visuals.bg_fill,
			.corner_radius_ = widget_visuals.corner_radius.at_most((char)math::round(0.3f * spacing.icon_width)),
			.stroke_ = widget_visuals.bg_stroke,
		},
		.check_stroke = widget_visuals.fg_stroke,
	};
}

<* The look of a separator. Rust: `StyleProvider<SeparatorStyle> for DefaultStyle`. *>
fn SeparatorStyle separator_style(StyleArgs* args) => { 6.0f, args.style.visuals.widgets.noninteractive.bg_stroke };

<* Class names of ComboBox. *>
module egui::combo_box;
import egui, emath, ecolor, epaint;
<* The class of an open combo box button. Rust: `ComboBox::CLASS_OPEN`. *>
const String CLASS_OPEN = "egui::combo_box::open";
