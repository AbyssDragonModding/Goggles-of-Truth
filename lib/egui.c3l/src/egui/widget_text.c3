<*
 RichText and WidgetText (egui/src/widget_text.rs).

 `WidgetText` is the text of a widget: plain text, a `RichText`, a `LayoutJob` or an already laid out `Galley`.
 `RichText` is a real struct with the Rust builder methods; it is a substruct of `WidgetText` (its only member is an
 inline `WidgetText` of kind RICH_TEXT), so a `RichText` value converts implicitly to `WidgetText` wherever one is
 expected (Rust: `impl From<RichText> for WidgetText`):

   ui.add(&&label::new(rich_text::new("Hi").strong().color(color32::RED)));
   WidgetText t = rich_text::new("x").small();
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* The variant of a `WidgetText`. Rust: the variants of `enum WidgetText`. *>
enum WidgetTextKind : char
{
	<*
	 Plain unstyled text. Rust: `WidgetText::Text`.
	 We have this as a special case, as it is the common-case, and it uses less memory than RICH_TEXT.
	*>
	TEXT,        // plain text, styled by the widget (Rust: `WidgetText::Text`)
	<*
	 Text and optional style choices for it. Rust: `WidgetText::RichText`.
	 Prefer TEXT if there is no styling, as it will be faster.
	*>
	RICH_TEXT,   // a `RichText` (Rust: `WidgetText::RichText`)
	<*
	 Use this `LayoutJob` when laying out the text. Rust: `WidgetText::LayoutJob`.

	 Only `LayoutJob.text` and `LayoutJob.sections` are guaranteed to be respected.

	 `TextWrapping.max_width`, `LayoutJob.halign`, `LayoutJob.justify` and `LayoutJob.first_row_min_height` will
	 likely be determined by the `Layout` of the `Ui` the widget is placed in. If you want all parts of the
	 `LayoutJob` respected, then convert it to a `Galley` and use GALLEY instead.

	 You can color the text however you want, or use `color32::PLACEHOLDER` which will be replaced with a color
	 chosen by the widget that paints the text.
	*>
	LAYOUT_JOB,  // a `LayoutJob` (Rust: `WidgetText::LayoutJob`), borrowed
	<*
	 Use exactly this galley when painting the text. Rust: `WidgetText::Galley`.

	 You can color the text however you want, or use `color32::PLACEHOLDER` which will be replaced with a color
	 chosen by the widget that paints the text.
	*>
	GALLEY,      // laid out text (Rust: `WidgetText::Galley`), borrowed
}

<*
 This is how you specify text for a widget. Rust: `egui::WidgetText`. The zero value is empty plain text
 (Rust: `WidgetText::default`).

 A lot of widgets accept anything convertible with `widget_text::from`, allowing you to pass in a `String`,
 `RichText`, `LayoutJob`, and more.

 Often a `WidgetText` is just a simple `String`, but it can be a `RichText` (text with color, style, etc), a
 `LayoutJob` (for when you want full control of how the text looks) or text that has already been laid out in a
 `Galley`.

 You can color the text however you want, or use `color32::PLACEHOLDER` which will be replaced with a color
 chosen by the widget that paints the text.

 The rich text fields are used by the TEXT and RICH_TEXT kinds (TEXT only uses `text_`); `job_` / `galley_` are
 borrowed and must outlive the widget. On a LAYOUT_JOB, `size` is remembered in `size_` and applied when it is laid out.
*>
struct WidgetText
{
	WidgetTextKind kind;
	String text_;                // the text (TEXT, RICH_TEXT)
	bool has_size;               // is `size_` set
	float size_;                 // font size override
	float extra_letter_spacing_; // extra space between letters, in points
	bool has_line_height;        // is `line_height_` set
	float line_height_;          // explicit line height
	bool has_family;             // is `family_` set
	FontFamily family_;          // font family override
	bool has_text_style;         // is `text_style_` set
	TextStyle text_style_;       // text style override
	Color32 background_color_;   // color behind the text (transparent = none)
	bool has_text_color;         // is `text_color_` set
	Color32 text_color_;         // text color override
	VariationCoords coords_;     // font variation coordinates
	bool code_;                  // monospace with code background
	bool strong_;                // extra contrast
	bool weak_;                  // faded
	bool strikethrough_;         // line through
	bool underline_;             // line below
	bool italics_;               // slanted
	bool raised_;                // aligned to the top of the row (superscript)
	LayoutJob* job_;             // for LAYOUT_JOB
	Galley* galley_;             // for GALLEY
}

<*
 Text and optional style choices for it: color, size, font, underline, ... Rust: `egui::RichText`.
 Converts implicitly to `WidgetText` (a RICH_TEXT one).

 The style choices (font, color) are applied to the entire text. For more detailed control, use
 `LayoutJob` instead.

 A `RichText` can be used in most widgets and helper functions, e.g. `Ui.label` and `Ui.button`.

   rich_text::new("Plain");
   rich_text::new("colored").color(color32::RED);
   rich_text::new("Large and underlined").size(20.0).underline();
*>
struct RichText
{
	inline WidgetText widget_text;
}

// ---------------------------------------------------------------------------
// RichText

<* True if there is no text. Rust: `RichText::is_empty`. *>
fn bool RichText.is_empty(&self) => self.widget_text.text_.len == 0;
<* The text. Rust: `RichText::text`. *>
fn String RichText.text(&self) => self.widget_text.text_;
<* Select the font size (in points). This overrides the value from `RichText.text_style`. Rust: `RichText::size`. *>
fn RichText RichText.size(self, float size) { self.widget_text.has_size = true; self.widget_text.size_ = size; return self; }
<*
 Extra spacing between letters, in points (may be negative). Default: 0.0. Rust: `RichText::extra_letter_spacing`.

 For even text it is recommended you round this to an even number of pixels, e.g. using `emath`'s gui rounding.
*>
fn RichText RichText.extra_letter_spacing(self, float spacing) { self.widget_text.extra_letter_spacing_ = spacing; return self; }
<*
 Explicit line height of the text in points (vertically centers the text in it). Rust: `RichText::line_height(Some(h))`.

 This is the distance between the bottom row of two subsequent lines of text. By default (see
 `no_line_height`), the line height is determined by the font.

 For even text it is recommended you round this to an even number of pixels, e.g. using `emath`'s gui rounding.
*>
fn RichText RichText.line_height(self, float line_height) { self.widget_text.has_line_height = true; self.widget_text.line_height_ = line_height; return self; }
<* Use the font's own line height. Rust: `RichText::line_height(None)`. *>
fn RichText RichText.no_line_height(self) { self.widget_text.has_line_height = false; return self; }
<*
 Select the font family. This overrides the value from `RichText.text_style`. Rust: `RichText::family`.

 Only the families available in `FontDefinitions.families` may be used.
*>
fn RichText RichText.family(self, FontFamily family) { self.widget_text.has_family = true; self.widget_text.family_ = family; return self; }
<* Select the font and size (size and family). This overrides the value from `RichText.text_style`. Rust: `RichText::font`. *>
fn RichText RichText.font(self, FontId font_id) => self.size(font_id.size).family(font_id.family);
<* Add a font variation coordinate, e.g. `.variation("wght", 700)`. Rust: `RichText::variation`. *>
macro RichText RichText.variation(self, tag, float coord)
{
	self.widget_text.coords_.push(tag, coord);
	return self;
}
<* Override the variation coordinates completely. Rust: `RichText::variations`. *>
fn RichText RichText.variations(self, TagCoord[] variations) { self.widget_text.coords_ = variation_coords::new(variations); return self; }
<* Override the `TextStyle`. Rust: `RichText::text_style`. *>
fn RichText RichText.text_style(self, TextStyle ts) { self.widget_text.has_text_style = true; self.widget_text.text_style_ = ts; return self; }
<* Set the `TextStyle` unless it has already been set. Rust: `RichText::fallback_text_style`. *>
fn RichText RichText.fallback_text_style(self, TextStyle ts) => self.widget_text.has_text_style ? self : self.text_style(ts);
<* Use the heading `TextStyle`. Rust: `RichText::heading`. *>
fn RichText RichText.heading(self) => self.text_style(HEADING);
<* Use the monospace `TextStyle`. Rust: `RichText::monospace`. *>
fn RichText RichText.monospace(self) => self.text_style(MONOSPACE);
<* Monospace label with different background color. Rust: `RichText::code`. *>
fn RichText RichText.code(self) { self.widget_text.code_ = true; return self.text_style(MONOSPACE); }
<* Extra strong text (stronger color). Rust: `RichText::strong`. *>
fn RichText RichText.strong(self) { self.widget_text.strong_ = true; return self; }
<* Extra weak text (fainter color). Rust: `RichText::weak`. *>
fn RichText RichText.weak(self) { self.widget_text.weak_ = true; return self; }
<* Draw a line under the text. If you want to control the line color, use `LayoutJob` instead. Rust: `RichText::underline`. *>
fn RichText RichText.underline(self) { self.widget_text.underline_ = true; return self; }
<* Draw a line through the text, crossing it out. If you want to control the strikethrough line color, use `LayoutJob` instead. Rust: `RichText::strikethrough`. *>
fn RichText RichText.strikethrough(self) { self.widget_text.strikethrough_ = true; return self; }
<* Tilt the characters to the right. Rust: `RichText::italics`. *>
fn RichText RichText.italics(self) { self.widget_text.italics_ = true; return self; }
<* Smaller text. Rust: `RichText::small`. *>
fn RichText RichText.small(self) => self.text_style(SMALL);
<* Small and raised, e.g. for exponents. Rust: `RichText::small_raised`. *>
fn RichText RichText.small_raised(self) => self.text_style(SMALL).raised();
<* Align text to the top of the row. Only applicable together with `RichText.small`. Rust: `RichText::raised`. *>
fn RichText RichText.raised(self) { self.widget_text.raised_ = true; return self; }
<* Fill-color behind the text. Rust: `RichText::background_color`. *>
fn RichText RichText.background_color(self, Color32 c) { self.widget_text.background_color_ = c; return self; }
<*
 Override text color (wins over strong/weak). Rust: `RichText::color`.

 If not set, `color32::PLACEHOLDER` will be used, which will be replaced with a color chosen by the widget that
 paints the text.
*>
fn RichText RichText.color(self, Color32 c) { self.widget_text.has_text_color = true; self.widget_text.text_color_ = c; return self; }

<*
 The explicit text color set by `RichText.color`, if any. Rust: `RichText::color_override`.

 This does not resolve colors from `RichText.strong`, `RichText.weak`, the style, or the widget that paints the
 text.
 @return? NO_TEXT_COLOR
*>
fn Color32? RichText.color_override(&self) => self.widget_text.has_text_color ? self.widget_text.text_color_ : NO_TEXT_COLOR~;

<*
 Read the font height of the selected text style (the height of a row of this text, in points).
 Rust: `RichText::font_height` (which takes a `FontsView`).
*>
fn float RichText.font_height(&self, Fonts* fonts, Style* style)
{
	WidgetText* w = &self.widget_text;
	FontId font_id = w.has_text_style ? w.text_style_.resolve(style) : font_selection::default_().resolve(style);
	if (w.has_size) font_id.size = w.size_;
	if (w.has_family) font_id.family = w.family_;
	return fonts.row_height(font_id);
}

<*
 The resolved text color: explicit color, else strong/weak/code colors, else the style's override color.
 Rust: `RichText::get_text_color` (private there).
 @return? NO_TEXT_COLOR
*>
fn Color32? RichText.get_text_color(&self, Visuals* visuals)
{
	WidgetText* w = &self.widget_text;
	if (w.has_text_color) return w.text_color_;
	if (w.strong_) return visuals.strong_text_color();
	if (w.weak_) return visuals.weak_text_color();
	if (w.code_ && visuals.code.has_text_color) return visuals.code.text_color;
	if (visuals.has_override_text_color) return visuals.override_text_color;
	return NO_TEXT_COLOR~;
}

<* The text format of this rich text. Rust: `RichText::into_text_and_format` (private there; the text is `text()`). *>
fn TextFormat RichText.text_format(&self, Style* style, FontSelection fallback_font, Align default_valign)
{
	WidgetText* w = &self.widget_text;
	Color32? text_color = self.get_text_color(&style.visuals);
	Color32 line_color = text_color ?? style.visuals.text_color();
	FontId font_id;
	if (style.has_override_font_id)
	{
		font_id = style.override_font_id;
	}
	else if (w.has_text_style)
	{
		font_id = w.text_style_.resolve(style);
	}
	else if (style.has_override_text_style)
	{
		font_id = style.override_text_style.resolve(style);
	}
	else
	{
		font_id = fallback_font.resolve(style);
	}
	if (w.has_size) font_id.size = w.size_;
	if (w.has_family) font_id.family = w.family_;
	TextFormat format = text_format::DEFAULT;
	format.font_id = font_id;
	format.extra_letter_spacing = w.extra_letter_spacing_;
	format.line_height = w.has_line_height ? w.line_height_ : 0.0f;
	format.color = text_color ?? color32::PLACEHOLDER;
	if (w.code_)
	{
		format.background = style.visuals.code.bg_color;
		format.expand_bg = 0.0f;
		format.background_margin = style.visuals.code.margin;
		format.background_corner_radius = style.visuals.code.corner_radius;
		format.background_stroke = style.visuals.code.stroke;
	}
	else
	{
		format.background = w.background_color_;
		format.expand_bg = 1.0f;
	}
	format.coords = w.coords_;
	format.italics = w.italics_;
	if (w.underline_) format.underline = { 1, line_color };
	if (w.strikethrough_) format.strikethrough = { 1, line_color };
	format.valign = w.raised_ ? Align.MIN : default_valign;
	return format;
}

<*
 Append to an existing `LayoutJob` (as a section of `layout_job`). Rust: `RichText::append_to`.

 Note that the color of the `RichText` must be set, or may default to an undesirable color.
*>
fn void RichText.append_to(&self, LayoutJob* layout_job, Style* style, FontSelection fallback_font, Align default_valign)
{
	layout_job.append(self.widget_text.text_, 0.0f, self.text_format(style, fallback_font, default_valign));
}

<* A one-section layout job of this text, allocated with `allocator`. Rust: `RichText::into_layout_job` (private there). *>
fn LayoutJob RichText.into_layout_job(&self, Allocator allocator, Style* style, FontSelection fallback_font, Align default_valign)
{
	return layout_job::single_section(allocator, self.widget_text.text_, self.text_format(style, fallback_font, default_valign));
}

<* NO_TEXT_COLOR: the rich text has no color of its own (Rust: `None`). *>
excuse NO_TEXT_COLOR;

// ---------------------------------------------------------------------------
// WidgetText

<* Maps a `RichText` (`WidgetText.map_rich_text`). *>
alias RichTextMapFn = fn RichText(RichText rich, void* user);

<* Apply `f` to TEXT and RICH_TEXT kinds (a TEXT becomes RICH_TEXT); others are unchanged. Rust: `WidgetText::map_rich_text`. *>
fn WidgetText WidgetText.map_rich_text(self, RichTextMapFn f, void* user = null)
{
	RichText* rich = self.as_rich_mut();
	if (rich) return f(*rich, user).widget_text;
	return self;
}

<* This text as a RichText to modify (a TEXT becomes RICH_TEXT), or null for LAYOUT_JOB and GALLEY. *>
fn RichText* WidgetText.as_rich_mut(&self) @private
{
	if (self.kind != TEXT && self.kind != RICH_TEXT) return null;
	self.kind = RICH_TEXT;
	return (RichText*)self;
}

<* True if there is no text. Rust: `WidgetText::is_empty`. *>
fn bool WidgetText.is_empty(&self)
{
	switch (self.kind)
	{
		case TEXT:
		case RICH_TEXT: return self.text_.len == 0;
		case LAYOUT_JOB: return self.job_.is_empty();
		case GALLEY: return self.galley_.is_empty();
	}
}

<* The text. Rust: `WidgetText::text`. *>
fn String WidgetText.text(&self)
{
	switch (self.kind)
	{
		case TEXT:
		case RICH_TEXT: return self.text_;
		case LAYOUT_JOB: return self.job_.text;
		case GALLEY: return self.galley_.text();
	}
}

<*
 Override the font size (of every section of a layout job). Rust: `WidgetText::size`.

 For GALLEY, this does nothing because it has already been laid out.
*>
fn WidgetText WidgetText.size(self, float size)
{
	if (self.kind == GALLEY) return self;
	if (self.kind == TEXT) self.kind = RICH_TEXT;
	self.has_size = true;
	self.size_ = size;
	return self;
}
<* Override the `TextStyle` if, and only if, this is a `RichText` (or plain text). Prefer using `RichText` directly! Rust: `WidgetText::text_style`. *>
fn WidgetText WidgetText.text_style(self, TextStyle ts)
{
	RichText* r = self.as_rich_mut();
	if (r) *r = r.text_style(ts);
	return self;
}
<* Set the `TextStyle` unless it has already been set. Prefer using `RichText` directly! Rust: `WidgetText::fallback_text_style`. *>
fn WidgetText WidgetText.fallback_text_style(self, TextStyle ts)
{
	RichText* r = self.as_rich_mut();
	if (r) *r = r.fallback_text_style(ts);
	return self;
}
<* Override text color if, and only if, this is a `RichText` (or plain text). Prefer using `RichText` directly! Rust: `WidgetText::color`. *>
fn WidgetText WidgetText.color(self, Color32 c)
{
	RichText* r = self.as_rich_mut();
	if (r) *r = r.color(c);
	return self;
}
<* Use the heading style. Prefer using `RichText` directly! Rust: `WidgetText::heading`. *>
fn WidgetText WidgetText.heading(self)
{
	RichText* r = self.as_rich_mut();
	if (r) *r = r.heading();
	return self;
}
<* Use the monospace style. Prefer using `RichText` directly! Rust: `WidgetText::monospace`. *>
fn WidgetText WidgetText.monospace(self)
{
	RichText* r = self.as_rich_mut();
	if (r) *r = r.monospace();
	return self;
}
<* Monospace with a code background. Prefer using `RichText` directly! Rust: `WidgetText::code`. *>
fn WidgetText WidgetText.code(self)
{
	RichText* r = self.as_rich_mut();
	if (r) *r = r.code();
	return self;
}
<* Extra contrast. Prefer using `RichText` directly! Rust: `WidgetText::strong`. *>
fn WidgetText WidgetText.strong(self)
{
	RichText* r = self.as_rich_mut();
	if (r) *r = r.strong();
	return self;
}
<* Faded color. Prefer using `RichText` directly! Rust: `WidgetText::weak`. *>
fn WidgetText WidgetText.weak(self)
{
	RichText* r = self.as_rich_mut();
	if (r) *r = r.weak();
	return self;
}
<* Line below the text. Prefer using `RichText` directly! Rust: `WidgetText::underline`. *>
fn WidgetText WidgetText.underline(self)
{
	RichText* r = self.as_rich_mut();
	if (r) *r = r.underline();
	return self;
}
<* Line through the text. Prefer using `RichText` directly! Rust: `WidgetText::strikethrough`. *>
fn WidgetText WidgetText.strikethrough(self)
{
	RichText* r = self.as_rich_mut();
	if (r) *r = r.strikethrough();
	return self;
}
<* Slanted text. Prefer using `RichText` directly! Rust: `WidgetText::italics`. *>
fn WidgetText WidgetText.italics(self)
{
	RichText* r = self.as_rich_mut();
	if (r) *r = r.italics();
	return self;
}
<* Use the small style. Prefer using `RichText` directly! Rust: `WidgetText::small`. *>
fn WidgetText WidgetText.small(self)
{
	RichText* r = self.as_rich_mut();
	if (r) *r = r.small();
	return self;
}
<* Small and raised. Prefer using `RichText` directly! Rust: `WidgetText::small_raised`. *>
fn WidgetText WidgetText.small_raised(self)
{
	RichText* r = self.as_rich_mut();
	if (r) *r = r.small_raised();
	return self;
}
<* Align to the top of the row. Prefer using `RichText` directly! Rust: `WidgetText::raised`. *>
fn WidgetText WidgetText.raised(self)
{
	RichText* r = self.as_rich_mut();
	if (r) *r = r.raised();
	return self;
}
<* Color behind the text. Prefer using `RichText` directly! Rust: `WidgetText::background_color`. *>
fn WidgetText WidgetText.background_color(self, Color32 c)
{
	RichText* r = self.as_rich_mut();
	if (r) *r = r.background_color(c);
	return self;
}

<*
 The layout job of this text, allocated with `allocator` (a copy for LAYOUT_JOB and GALLEY kinds).
 Rust: `WidgetText::into_layout_job` (which returns an `Arc<LayoutJob>`).
*>
fn LayoutJob WidgetText.into_layout_job(&self, Allocator allocator, Style* style, FontSelection fallback_font, Align default_valign)
{
	switch (self.kind)
	{
		case TEXT:
			TextFormat format = text_format::DEFAULT;
			format.font_id = font_selection::default_().resolve(style);
			format.color = color32::PLACEHOLDER;
			format.valign = default_valign;
			return layout_job::simple_format(allocator, self.text_, format);
		case RICH_TEXT:
			return ((RichText){ *self }).into_layout_job(allocator, style, fallback_font, default_valign);
		case LAYOUT_JOB:
			LayoutJob job = self.job_.clone(allocator);
			if (self.has_size) foreach (&section : job.sections) section.format.font_id.size = self.size_;
			return job;
		case GALLEY:
			return self.galley_.job.clone(allocator);
	}
}

<*
 Layout with wrap mode based on the containing `Ui`.

 Lay out the text for `ui`: wrapping per `wrap_mode` (null: `ui.wrap_mode()`) at `available_width`, with
 `fallback_font` for text without its own font. Uncolored text is `color32::PLACEHOLDER`: paint the galley with
 a fallback color. Rust: `WidgetText::into_galley`.
*>
fn Galley* WidgetText.into_galley(&self, Ui* ui, TextWrapMode* wrap_mode, float available_width, FontSelection fallback_font)
{
	Align valign = ui.text_valign();
	TextWrapMode mode = wrap_mode ? *wrap_mode : ui.wrap_mode();
	TextWrapping wrapping = text_wrapping::from_wrap_mode_and_width(mode, available_width);
	return self.into_galley_impl(ui.ctx, &ui.style, wrapping, fallback_font, valign);
}

<* Lay out the text with explicit wrapping. Rust: `WidgetText::into_galley_impl`. *>
fn Galley* WidgetText.into_galley_impl(&self, Context* ctx, Style* style, TextWrapping text_wrapping, FontSelection fallback_font, Align default_valign)
{
	switch (self.kind)
	{
		case TEXT:
			Color32 color = style.visuals.has_override_text_color ? style.visuals.override_text_color : color32::PLACEHOLDER;
			FontId font_id = font_selection::default_().resolve_with_fallback(style, fallback_font);
			TextFormat format = text_format::DEFAULT;
			format.font_id = font_id;
			format.color = color;
			format.valign = default_valign;
			format.line_height = ctx.fonts().row_height(font_id) + style.spacing.extra_text_line_spacing;
			LayoutJob job = layout_job::simple_format(ctx.frame_alloc, self.text_, format);
			job.wrap = text_wrapping;
			return ctx.layout_job(job);
		case RICH_TEXT:
		case LAYOUT_JOB:
			LayoutJob job = self.into_layout_job(ctx.frame_alloc, style, fallback_font, default_valign);
			job.wrap = text_wrapping;
			return ctx.layout_job(job);
		case GALLEY:
			return self.galley_;
	}
}

<* Constructors of `WidgetText` (Rust: its `From` impls and associated functions). *>
module egui::widget_text;
import egui, emath, ecolor, epaint, std::core::mem::alloc;

<* Plain text. Rust: `WidgetText::Text` / `From<&str>`. *>
fn WidgetText from_str(String text) => { .kind = TEXT, .text_ = text };
<* Rich text. Rust: `WidgetText::RichText` / `From<RichText>` (a `RichText` also converts implicitly). *>
fn WidgetText from_rich_text(RichText text) => text.widget_text;
<* A layout job, borrowed. Rust: `WidgetText::LayoutJob` / `From<LayoutJob>`. *>
fn WidgetText from_layout_job(LayoutJob* job) => { .kind = LAYOUT_JOB, .job_ = job };
<* A galley, borrowed. Rust: `WidgetText::Galley` / `From<Arc<Galley>>`. *>
fn WidgetText from_galley(Galley* galley) => { .kind = GALLEY, .galley_ = galley };

<*
 Any of: a `String`, `RichText`, `WidgetText`, `LayoutJob*` or `Galley*` as a WidgetText.
 Rust: `impl Into<WidgetText>`.
*>
macro WidgetText from(x)
{
	$switch:
		$case $Typeof(x)::typeid == WidgetText::typeid: return x;
		$case $Typeof(x)::typeid == RichText::typeid: return x.widget_text;
		$case $Typeof(x)::typeid == LayoutJob*::typeid: return from_layout_job(x);
		$case $Typeof(x)::typeid == Galley*::typeid: return from_galley(x);
		$default: return from_str((String)x);
	$endswitch
}

<*
 Concatenate several differently styled pieces of text into a single `WidgetText` (one layout job, allocated with
 the frame allocator). Rust: `WidgetText::concat`.

 The pieces are laid out as one paragraph, without any spacing between them. The style and vertical text
 alignment of `ui` is used for the pieces, so the result should be used in that same `ui`.

 See also `concat_with_valign` and `RichText.append_to` for more control over the resulting `LayoutJob`.
*>
fn WidgetText concat(Ui* ui, RichText[] parts) => concat_with_valign(&ui.style, ui.text_valign(), parts, ui.ctx.frame_alloc);

<*
 Same as `concat`, but with an explicit `Style` and vertical text alignment: concatenates rich texts into one
 layout job, allocated (job and text) with `allocator`. Rust: `WidgetText::concat_with_valign`.

 `valign` is how each piece is aligned against the others, and is usually `Ui.text_valign`.
*>
fn WidgetText concat_with_valign(Style* style, Align valign, RichText[] parts, Allocator allocator = tmem)
{
	LayoutJob* job = alloc::new(allocator, LayoutJob);
	job.init(allocator);
	foreach (&part : parts) part.append_to(job, style, font_selection::default_(), valign);
	return from_layout_job(job);
}

<* Constructors of `RichText` (Rust: `RichText::...`). *>
module egui::rich_text;
import egui, emath, ecolor, epaint;

<* Plain styled text. Rust: `RichText::new(text)` (also `From<&str>`). *>
fn RichText new(String text) => { { .kind = RICH_TEXT, .text_ = text } };
<* Rust: `RichText::default`. *>
fn RichText default_() => new("");
