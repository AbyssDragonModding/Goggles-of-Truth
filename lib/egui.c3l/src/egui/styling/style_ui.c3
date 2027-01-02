<*
 The widget styling framework: the hooks widgets and containers call, and the Context / Ui API
 (a C3 extension).

 Widgets call one function, `Ui.style_widget`, with the `WidgetVisuals` they would paint with. Without a
 stylesheet it returns null at once and changes nothing, so egui paints exactly as before. With one, it resolves
 the widget's style, runs its transition, writes the result into the visuals (colors, border, radius,
 foreground, expansion) and returns the `WidgetLook`; the widget then paints its background with
 `Ui.paint_styled` (which returns false when egui's own painting with the written visuals is enough).
 Layout properties (padding, sizes, fonts) are read before allocating with `Ui.style_props`. Containers use
 `Ui.style_container` on their `Frame`.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse, std::collections::list;

// ---------------------------------------------------------------------------
// Context API

<*
 Install `sheet` as the stylesheet of every widget (borrowed: it must outlive the installation; null turns the
 framework off and egui paints as before). This does not touch `Visuals`; see `use_theme`.
*>
fn void Context.set_style_sheet(&self, StyleSheet* sheet)
{
	if (!sheet && !self.style_engine_) return;
	if (!self.style_engine_)
	{
		self.style_engine_ = alloc::new(self.allocator ?: mem, StyleEngine);
		self.style_engine_.init(self.allocator ?: mem);
	}
	self.style_engine_.set_sheet(sheet);
	self.request_repaint();
}

<* The installed stylesheet, or null. *>
fn StyleSheet* Context.style_sheet(&self) => self.style_engine_ ? self.style_engine_.sheet : null;

<* Is a stylesheet installed? *>
fn bool Context.has_style_sheet(&self) => self.style_engine_ != null && self.style_engine_.sheet != null;

<*
 Switch to the theme `sheet`: apply its visuals (its `@base` theme's, or the current dark/light mode's, with its
 `@visuals` settings) as the fallback base layer, and install it as the stylesheet. Null uninstalls the sheet
 (the visuals stay).
*>
fn void Context.use_theme(&self, StyleSheet* sheet)
{
	if (sheet && sheet.has_visuals()) self.set_visuals(sheet.visuals(self.style.visuals.dark_mode));
	self.set_style_sheet(sheet);
}

<* Make texture `id` (`size` texture pixels) available to stylesheets as `background-image: texture(name)`. *>
fn void Context.register_style_texture(&self, String name, TextureId id, Vec2 size)
{
	if (!self.style_engine_)
	{
		self.style_engine_ = alloc::new(self.allocator ?: mem, StyleEngine);
		self.style_engine_.init(self.allocator ?: mem);
	}
	self.style_engine_.register_texture(name, id, size);
}

<* The style engine (null until a sheet or texture was installed). *>
fn StyleEngine* Context.style_engine(&self) => self.style_engine_;

<* Free the style engine (called by `Context.free`). *>
fn void Context.free_style_engine(&self)
{
	if (!self.style_engine_) return;
	self.style_engine_.free();
	alloc::free(self.allocator ?: mem, self.style_engine_);
	self.style_engine_ = null;
}

// ---------------------------------------------------------------------------
// Widget hooks

<*
 Style a widget: the one call every styled widget makes, after it has its `response`, with the `visuals` it is
 about to paint with.

 Returns null when no stylesheet is installed (nothing changes). Otherwise resolves the rules for `kind`, the
 widget's `classes`, its states (from the response, plus `extra` such as `selected` / `open`) and the Ui it is
 in; runs the widget's transition; writes colors, border, radius, foreground stroke and expansion into `visuals`;
 sets the cursor while hovered; and returns the look (frame allocated, valid for this pass) for `paint_styled`.
*>
fn WidgetLook* Ui.style_widget(&self, WidgetKind kind, Response* response, WidgetVisuals* visuals, ClassName[] classes = {}, StyleStates extra = {})
{
	if (!self.ctx || !self.ctx.has_style_sheet()) return null;
	WidgetLook* look = self.style_look(kind, response.id, visuals, classes, response.style_states().union_(extra));
	if (look.props.has(CURSOR) && response.hovered()) self.ctx.set_cursor_icon(look.props.cursor);
	return look;
}

<*
 Style something that has no `Response` of its own (a bar, a backdrop, a table cell, a part of a widget) as `kind`
 in the states `states`: like `style_widget`, but the states are given. `id` keys its transition. `parent` is the
 Ui its ancestors start at (default: this Ui). Null without a stylesheet; frame allocated.
*>
fn WidgetLook* Ui.style_look(&self, WidgetKind kind, Id id, WidgetVisuals* visuals, ClassName[] classes = {}, StyleStates states = {}, UiStack* parent = null)
{
	if (!self.ctx || !self.ctx.has_style_sheet()) return null;
	StyleEngine* engine = self.ctx.style_engine_;
	if (!self.enabled) states.disabled = true;
	StyleQuery q = { .kind = kind, .id = id, .classes = classes, .states = states, .parent = parent ?: self.stack_ };
	WidgetLook* look = alloc::new(self.frame_mem(), WidgetLook);
	look.kind = kind;
	look.states = states.with_inactive();
	look.props = engine.resolve(&q);
	LookValues target = look_values_from_visuals(visuals);
	target.apply_props(&look.props);
	float duration = look.props.has(TRANSITION_DURATION) ? look.props.transition_duration : 0.0f;
	StyleEasing easing = look.props.has(TRANSITION_EASING) ? look.props.transition_easing : { .kind = EASE };
	look.v = engine.transition(self.ctx, id.with("egui::styling").with_int(kind.ordinal), target, duration, easing);
	look.write_visuals(visuals);
	return look;
}

<*
 Does the look paint a box: a visible fill, a border or a shadow (after the sheet; e.g. a frameless widget
 whose rule sets a `background`)?
*>
fn bool WidgetLook.has_box(&self)
{
	if (self.v.fill.is_visible() || self.v.shadow_count > 0) return true;
	for (int i = 0; i < 4; i++) if (self.v.border_width[i] > 0 && self.v.border_color[i][3] != 0) return true;
	if (self.props.has(BACKGROUND_IMAGE) && self.props.background_image.len > 0) return true;
	return self.v.outline_width > 0 && self.v.outline_color[3] != 0;
}

<* Paint the whole look (fill, shadows, border, outline, image) over `rect` with the framework's painter, if it has a box. *>
fn void Ui.paint_look(&self, WidgetLook* look, Rect rect)
{
	if (!look || !look.has_box()) return;
	self.painter.add(look.to_shape(rect, self.ctx, self.frame_mem()));
}

<*
 Paint the background of a styled widget over `rect` if its look needs the framework's painter (gradients,
 shadows, per-side borders, images, outlines). Returns false (painting nothing) when `look` is null or egui's
 own painting with the visuals `style_widget` wrote is enough; the widget then paints as usual:

   if (!ui.paint_styled(look, rect)) ui.painter.rect(rect, v.corner_radius, v.bg_fill, v.bg_stroke);
*>
fn bool Ui.paint_styled(&self, WidgetLook* look, Rect rect)
{
	if (!look || !look.is_rich()) return false;
	self.painter.add(look.to_shape(rect, self.ctx, self.frame_mem()));
	return true;
}

<*
 The cascaded properties of a widget about to be laid out (for padding, sizes, fonts), in the states `states`
 (default: inactive). Null without a stylesheet. Frame allocated.
*>
fn StyleProps* Ui.style_props(&self, WidgetKind kind, ClassName[] classes = {}, StyleStates states = {})
{
	if (!self.ctx || !self.ctx.has_style_sheet()) return null;
	if (!self.enabled) states.disabled = true;
	StyleQuery q = { .kind = kind, .classes = classes, .states = states, .parent = self.stack_ };
	StyleProps* p = alloc::new(self.frame_mem(), StyleProps);
	*p = self.ctx.style_engine_.resolve(&q);
	return p;
}

<*
 Style a container's `frame` before it is shown: margins (padding, margin), fill, border, radius and shadow
 are written into it, and the look is returned for `Ui.paint_styled_frame` (null without a stylesheet: nothing
 changes). `self` is the Ui the frame is shown in; `kind` the container kind (window, panel, menu, ...).
*>
fn WidgetLook* Ui.style_container(&self, WidgetKind kind, Frame* frame)
{
	if (!self.ctx || !self.ctx.has_style_sheet()) return null;
	StyleEngine* engine = self.ctx.style_engine_;
	// The container's own Ui (e.g. a window's Area Ui) is the subject, its parents are the ancestors.
	UiStack* parent = self.stack_;
	ClassName[] classes;
	if (parent && (parent.info.has_kind || parent.info.tags.contains(STYLE_KIND_TAG)) && parent.style_kind() == kind)
	{
		classes = parent.classes.as_slice();
		parent = parent.parent;
	}
	StyleStates states;
	if (!self.enabled) states.disabled = true;
	StyleQuery q = { .kind = kind, .id = self.id, .classes = classes, .states = states, .parent = parent, .is_ui = true };
	WidgetLook* look = alloc::new(self.frame_mem(), WidgetLook);
	look.kind = kind;
	look.states = states.with_inactive();
	look.props = engine.resolve(&q);
	WidgetVisuals base = {
		.bg_fill = frame.fill_,
		.weak_bg_fill = frame.fill_,
		.bg_stroke = frame.stroke_,
		.corner_radius = frame.corner_radius_,
		.fg_stroke = { 1.0f, self.style.visuals.text_color() },
	};
	look.v = look_values_from_visuals(&base);
	if (frame.shadow_.color[3] != 0)
	{
		look.v.shadows[0] = {
			.offset = { frame.shadow_.offset[0], frame.shadow_.offset[1] },
			.blur = frame.shadow_.blur,
			.spread = frame.shadow_.spread,
			.color = frame.shadow_.color,
		};
		look.v.shadow_count = 1;
	}
	look.v.apply_props(&look.props);
	if (look.props.is_empty()) return look;
	look.write_frame_margins(frame);
	if (look.is_rich())
	{
		// The framework paints it (see `FramePrepared.paint`); keep the frame's stroke width for the layout.
		frame.fill_ = look.fill_color();
		frame.stroke_ = { look.v.border_width[0], color32::TRANSPARENT };
		frame.shadow_ = epaint::SHADOW_NONE;
		frame.corner_radius_ = look.v.corner_radius();
	}
	else
	{
		look.write_frame(frame);
		// Keep egui's own shadow if the sheet did not set one.
		if (!look.props.has(BOX_SHADOW) && look.v.shadow_count == 1)
		{
			BoxShadow s = look.v.shadows[0];
			frame.shadow_ = { { (ichar)s.offset.x, (ichar)s.offset.y }, (char)s.blur, (char)s.spread, s.color };
		}
	}
	return look;
}

<*
 Reserve the paint-order slot for the box of a styled `Ui` (see `paint_ui_look`), before its contents are painted.
 Returns -1 (and reserves nothing, so the shapes stay as before) without a stylesheet.
*>
fn sz Ui.reserve_ui_look(&self) => self.ctx && self.ctx.has_style_sheet() ? (sz)self.painter.add_placeholder() : -1;

<*
 Paint the box of `child`, a `Ui` styled as `kind` (`toolbar`, `grid_menu_section`): its `background`, `border`,
 corner radii and `box-shadow` over `rect`, into the slot `bg_idx` reserved with `reserve_ui_look` before the
 child's contents (`self` is the Ui whose painter reserved it: the child or its parent). The child's classes count
 as the subject's, its parents are the ancestors. Returns the look; null (painting nothing) without a stylesheet.
 A C3 extension.
*>
fn WidgetLook* Ui.paint_ui_look(&self, WidgetKind kind, Ui* child, sz bg_idx, Rect rect)
{
	if (bg_idx < 0 || !self.ctx || !self.ctx.has_style_sheet()) return null;
	WidgetVisuals wv = { .fg_stroke = { 1.0f, self.style.visuals.text_color() } };
	WidgetLook* look = self.style_look(kind, child.id, &wv, child.stack_.classes.as_slice(), {}, child.stack_.parent);
	if (look.has_box()) self.painter.set((usz)bg_idx, look.to_shape(rect, self.ctx, self.frame_mem()));
	return look;
}

<*
 The container kind of a frame shown directly in a Ui of kind `parent` (its Area or panel), or FRAME. A Ui given a
 style kind (`UiStackInfo.with_style_kind`) gives its own.
*>
fn WidgetKind container_kind_of(UiStack* parent)
{
	if (!parent) return FRAME;
	if (try k = parent.info.tags.get_downcast(STYLE_KIND_TAG, WidgetKind)) return *k;
	if (!parent.info.has_kind) return FRAME;
	switch (parent.info.kind)
	{
		case WINDOW:
		case MENU:
		case POPUP:
		case PICKER:
		case TOOLTIP:
		case MODAL:
		case LEFT_PANEL:
		case RIGHT_PANEL:
		case TOP_PANEL:
		case BOTTOM_PANEL:
			return parent.info.kind.widget_kind();
		default:
			return FRAME;
	}
}

// ---------------------------------------------------------------------------
// Class scopes

<*
 Run `@body` in a child Ui that has style class `class`: every widget inside matches `.class` as if it had the
 class itself (and `.class` also matches the scope as an ancestor, e.g. `.toolbar > button`).

   ui.@with_class("danger"; Ui* d) { d.button("Delete"); };
*>
macro Response Ui.@with_class(&self, String class; @body(Ui* ui))
{
	UiStackInfo info;
	info.tags.insert(STYLE_SCOPE_TAG);
	return self.@scope_builder(ui_builder::new().ui_stack_info(info).with_class(class); Ui* child) { @body(child); };
}

<* Add a style class to a button (`ui.add(&&button::new("Save").class("primary"))`; same as `with_class`). *>
fn Button Button.class(self, ClassName class) => self.with_class(class);
<* Add a style class to a checkbox (same as `with_class`). *>
fn Checkbox Checkbox.class(self, ClassName class) => self.with_class(class);

// ---------------------------------------------------------------------------
// Helpers for atom-based widgets (buttons, checkboxes, radio buttons)

<* Apply the text properties (font size and family, letter spacing) to text the widget did not size itself. *>
fn void StyleProps.apply_to_widget_text(&self, WidgetText* w)
{
	// Plain text lays out with the default font and ignores the overrides: make it rich text (same text) first.
	if (w.kind == TEXT && (self.has_font() || self.has(LETTER_SPACING))) w.kind = RICH_TEXT;
	if (self.has(FONT_SIZE) && !w.has_size)
	{
		w.has_size = true;
		w.size_ = self.font_size;
	}
	if (self.has(FONT_FAMILY) && !w.has_family)
	{
		w.has_family = true;
		w.family_ = self.font_family;
	}
	if (self.has(LETTER_SPACING) && w.extra_letter_spacing_ == 0.0f) w.extra_letter_spacing_ = self.letter_spacing;
}

<* Apply the text properties to every text atom. *>
fn void StyleProps.apply_to_atoms(&self, Atoms* atoms)
{
	if (!self.has_font() && !self.has(LETTER_SPACING)) return;
	foreach (&a : atoms.as_slice())
	{
		if (a.kind.tag == TEXT) self.apply_to_widget_text(&a.kind.text);
	}
}

<*
 Apply the layout properties to an atom layout style before allocation: padding and margin (the frame's
 margins), min / fixed / max size and `text-align` (the horizontal alignment of the atoms).
*>
fn void StyleProps.apply_to_atom_layout(&self, AtomLayoutStyle* style)
{
	style.frame.inner_margin_ = self.padding_or(style.frame.inner_margin_);
	style.frame.outer_margin_ = self.margin_or(style.frame.outer_margin_);
	style.min_size = self.constrain_size(style.min_size);
	if (self.has(TEXT_ALIGN))
	{
		Align2 a = style.has_align2 ? style.align2 : emath::CENTER_CENTER;
		a[0] = self.text_align;
		style.has_align2 = true;
		style.align2 = a;
	}
}

<* Max size of a widget (`max-width` / `max-height`; infinity when unset). *>
fn Vec2 StyleProps.max_size(&self)
{
	return { self.has(MAX_WIDTH) ? self.max_width : float::inf, self.has(MAX_HEIGHT) ? self.max_height : float::inf };
}

<*
 Style the frame of an allocated atom widget (`Button`, `ComboBox` button, ...): `frame` and `text_color` are
 what egui would paint; the look of `kind` replaces them. A frame egui would not paint at all (a frameless
 button) only takes the text color. Rich looks are painted here, under the atoms, and the frame is cleared.
 Returns the look (null without a stylesheet).
*>
fn WidgetLook* Ui.style_atom_frame(&self, WidgetKind kind, Response* response, Frame* frame, Color32* text_color, float* faux_bold, ClassName[] classes = {}, StyleStates extra = {})
{
	if (!self.ctx || !self.ctx.has_style_sheet()) return null;
	bool has_box = frame.fill_[3] != 0 || (frame.stroke_.width > 0 && frame.stroke_.color[3] != 0) || frame.shadow_.color[3] != 0;
	WidgetVisuals wv = {
		.bg_fill = frame.fill_,
		.weak_bg_fill = frame.fill_,
		.bg_stroke = frame.stroke_,
		.corner_radius = frame.corner_radius_,
		.fg_stroke = { 1.0f, *text_color },
	};
	WidgetLook* look = self.style_widget(kind, response, &wv, classes, extra);
	*text_color = wv.fg_stroke.color;
	*faux_bold = look.props.faux_bold_offset(look.props.has(FONT_SIZE) ? look.props.font_size : self.style.text_style_font(BUTTON).size);
	if (!has_box) return look;
	if (look.is_rich())
	{
		look.v.width = 0;
		look.v.height = 0;
		self.paint_styled(look, frame.outer_margin_.shrink_rect(response.rect));
		frame.fill_ = color32::TRANSPARENT;
		frame.stroke_.color = color32::TRANSPARENT;
		frame.shadow_ = epaint::SHADOW_NONE;
	}
	else
	{
		frame.fill_ = wv.bg_fill;
		frame.stroke_ = wv.bg_stroke;
		frame.corner_radius_ = wv.corner_radius;
	}
	return look;
}

<*
 Style a text widget (label, link) of `kind`: paints its background box, if the look has one, under the text
 that follows, and returns the text color (`text_color` unchanged without a stylesheet).
*>
fn Color32 Ui.style_text_widget(&self, WidgetKind kind, Response* response, Color32 text_color, ClassName[] classes = {})
{
	if (!self.ctx || !self.ctx.has_style_sheet()) return text_color;
	WidgetVisuals wv = { .fg_stroke = { 1.0f, text_color } };
	WidgetLook* look = self.style_widget(kind, response, &wv, classes);
	if (!look) return text_color;
	if (!self.paint_styled(look, response.rect) && (wv.bg_fill[3] != 0 || (wv.bg_stroke.width > 0 && wv.bg_stroke.color[3] != 0)))
	{
		self.painter.rect(response.rect.expand(wv.expansion), wv.corner_radius, wv.bg_fill, wv.bg_stroke, INSIDE);
	}
	return wv.fg_stroke.color;
}

<* Style this button as `kind` (e.g. `drag_value`) instead of `button` / `selectable`. *>
fn Button Button.style_kind(self, WidgetKind kind) { self.style_kind_ = kind; return self; }
