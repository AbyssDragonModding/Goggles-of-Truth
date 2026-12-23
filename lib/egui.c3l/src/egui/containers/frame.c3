<*
 Frame: a background, border, shadow and margins around some contents (egui/src/containers/frame.rs).

   frame::group(&ui.style).show(ui, fn (Ui* ui, void* d) { ui.label("Inside a frame"); });
   frame::new().fill(color32::DARK_GRAY).inner_margin(margin::same(8)).show(ui, &my_contents, app);

 For code that wants to add contents without a closure, use begin/end:

   FramePrepared p = frame::group(&ui.style).begin(ui);
   p.content_ui.label("...");
   p.end(ui);
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<*
 A frame around some content, including margin, colors, etc. Rust: `egui::Frame`.

 Definitions: the total (outer) size of a frame is
 `content_size + inner_margin + 2 * stroke.width + outer_margin`.
 Everything within the stroke is filled with the fill color (if any).
 The four rectangles, from inside to outside, are:

 `content_rect`: the rectangle that is made available to the inner `Ui` or widget.
 `fill_rect`: the rectangle that is filled with the fill color (inside the stroke, if any).
 `widget_rect`: the interactive part of the widget (what senses clicks etc).
 `outer_rect`: what is allocated in the outer `Ui`, and is what is returned by `Response.rect`.

 If you want to change the color of the frame based on the response of the widget, you need to break it
 up into multiple steps with `Frame.begin`. You can also respond to the hovering of the frame itself.
 Note that you cannot change the margins after calling `begin`.
*>
struct Frame
{
	<*
	 Margin within the painted frame (between the stroke and the contents).
	 Known as `padding` in CSS.
	*>
	Margin inner_margin_;
	<*
	 Margin outside the painted frame (outside the stroke).
	 Similar to what is called `margin` in CSS.
	 However, egui does NOT do "Margin Collapse" like in CSS, i.e. when placing two frames next to each
	 other, the distance between their borders is the SUM of their outer margins.
	 In CSS the distance would be the MAX of their outer margins.
	 Supporting margin collapse is difficult, and would require complicating the already complicated egui
	 layout code. Consider using `Spacing.item_spacing` for adding space between widgets.
	*>
	Margin outer_margin_;
	<*
	 The rounding of the _outer_ corner of the stroke (or, if there is no stroke, the outer corner of
	 the fill). In other words, this is the corner radius of the _widget rect_.
	*>
	CornerRadius corner_radius_;
	<* Optional drop-shadow behind the frame. *>
	Shadow shadow_;
	<*
	 The background fill color of the frame, within the stroke.
	 Known as `background` in CSS.
	*>
	Color32 fill_;
	<*
	 The width and color of the outline around the frame.
	 The width of the stroke is part of the total margin/padding of the frame.
	*>
	Stroke stroke_;
}

<* Margin within the painted frame. Known as `padding` in CSS. Rust: `Frame::inner_margin`. *>
fn Frame Frame.inner_margin(self, Margin m) { self.inner_margin_ = m; return self; }
<*
 Margin outside the painted frame. Similar to what is called `margin` in CSS. Rust: `Frame::outer_margin`.

 However, egui does NOT do "Margin Collapse" like in CSS, i.e. when placing two frames next to each
 other, the distance between their borders is the SUM of their outer margins. In CSS the distance would
 be the MAX of their outer margins. Consider using `Spacing.item_spacing` for adding space between widgets.
*>
fn Frame Frame.outer_margin(self, Margin m) { self.outer_margin_ = m; return self; }
<*
 The rounding of the _outer_ corner of the stroke (or, if there is no stroke, the outer corner of the
 fill). In other words, this is the corner radius of the _widget rect_. Rust: `Frame::corner_radius`.
*>
fn Frame Frame.corner_radius(self, CornerRadius cr) { self.corner_radius_ = cr; return self; }
<* Optional drop-shadow behind the frame. Rust: `Frame::shadow`. *>
fn Frame Frame.shadow(self, Shadow s) { self.shadow_ = s; return self; }
<* The background fill color of the frame, within the stroke. Known as `background` in CSS. Rust: `Frame::fill`. *>
fn Frame Frame.fill(self, Color32 c) { self.fill_ = c; return self; }
<*
 The width and color of the outline around the frame.
 The width of the stroke is part of the total margin/padding of the frame. Rust: `Frame::stroke`.
*>
fn Frame Frame.stroke(self, Stroke s) { self.stroke_ = s; return self; }
<*
 Opacity multiplier in gamma space (of fill, stroke and shadow). For instance, multiplying with `0.5`
 will make the frame half transparent. Rust: `Frame::multiply_with_opacity`.
*>
fn Frame Frame.multiply_with_opacity(self, float opacity)
{
	self.fill_ = self.fill_.gamma_multiply(opacity);
	self.stroke_.color = self.stroke_.color.gamma_multiply(opacity);
	self.shadow_.color = self.shadow_.color.gamma_multiply(opacity);
	return self;
}

<*
 Make this frame invisible by setting background, stroke color and shadow to transparent.
 Will not affect layout or contents. Rust: `Frame::invisible`.
*>
fn Frame Frame.invisible(self)
{
	self.fill_ = color32::TRANSPARENT;
	self.stroke_.color = color32::TRANSPARENT;
	self.shadow_ = epaint::SHADOW_NONE;
	return self;
}

<*
 Handle `stroke` and `expansion` without affecting layout.
 Rust: `Frame::apply_stroke_and_expansion_without_layout_shift`.

 This handles `expansion` by subtracting it from the outer margin and adding it to the inner margin.
 It also corrects for `stroke`, by subtracting the stroke width from `inner_margin`.

 Any stroke already on the frame is replaced, and its width is given back to the `inner_margin`,
 so calling this again to change the stroke is fine.
 The `expansion` is not tracked though, so it is applied on top of any earlier expansion.

 Use this when stroke or expansion might change on hover, and you don't want it to cause layout shifts.
*>
fn Frame Frame.apply_stroke_and_expansion_without_layout_shift(self, Stroke stroke, float expansion)
{
	self.outer_margin_ = self.outer_margin_ - margin::from_f32(expansion);
	self.inner_margin_ = self.inner_margin_ + margin::from_f32(expansion + self.stroke_.width - stroke.width);
	self.stroke_ = stroke;
	return self;
}

<* How much extra space the frame uses up compared to the content: inner margin + stroke width + outer margin. Rust: `Frame::total_margin`. *>
fn MarginF32 Frame.total_margin(&self)
	=> margin_f32::from_i8s(self.inner_margin_) + self.stroke_.width + margin_f32::from_i8s(self.outer_margin_);

<* Calculate the `fill_rect` from the `content_rect`: the rectangle that is filled with the fill color (inside the stroke, if any). Rust: `Frame::fill_rect`. *>
fn Rect Frame.fill_rect(&self, Rect content_rect) => content_rect + self.inner_margin_;

<* Calculate the `widget_rect` from the `content_rect`: the visible and interactive rectangle (fill and stroke). Rust: `Frame::widget_rect`. *>
fn Rect Frame.widget_rect(&self, Rect content_rect) => (content_rect + self.inner_margin_).expand(self.stroke_.width);

<*
 Calculate the `outer_rect` from the `content_rect`: the rectangle including the outer margin, which is what
 is allocated in the outer `Ui` (and returned by `Response.rect`). Rust: `Frame::outer_rect`.
*>
fn Rect Frame.outer_rect(&self, Rect content_rect) => self.widget_rect(content_rect) + self.outer_margin_;

<*
 Paint this frame as a shape: shadow, fill and stroke around `content_rect`. The shadow and the rect are
 put in a `Shape` list allocated with `allocator`. Rust: `Frame::paint`.
*>
fn Shape Frame.paint(&self, Rect content_rect, Allocator allocator = tmem)
{
	Rect widget_rect = self.widget_rect(content_rect);
	Shape frame_shape = shape::rect(widget_rect, self.corner_radius_, self.fill_, self.stroke_, INSIDE);
	if (self.shadow_ == epaint::SHADOW_NONE) return frame_shape;
	Shape[] shapes = alloc::new_array(allocator, Shape, 2);
	shapes[0] = shape::from(self.shadow_.as_shape(widget_rect, self.corner_radius_));
	shapes[1] = frame_shape;
	return shape::vec(shapes);
}

<*
 Show using dynamic dispatch; same as `show` here (Rust boxes the closure). The returned response has the
 rect of the entire frame, including margins. Rust: `Frame::show_dyn`.
*>
fn InnerResponse Frame.show_dyn(&self, Ui* ui, UiFn add_contents, void* user = null) => self.show(ui, add_contents, user);

<* Total space taken by margins and stroke on each axis. Rust: `Frame::total_margin().sum()`. *>
fn Vec2 Frame.total_margin_sum(&self) => self.inner_margin_.sum() + self.outer_margin_.sum() + vec2::splat(2.0f * self.stroke_.width);

<* A frame whose contents are being added. Rust: `egui::containers::frame::Prepared`. *>
alias Prepared = FramePrepared;

<* A frame whose contents are being added. Rust: `egui::containers::frame::Prepared`. *>
struct FramePrepared
{
	<* The frame that was prepared. The margin has already been read and used, but the rest of the fields may be modified. *>
	Frame frame;
	sz shadow_idx;  // placeholder shape for the shadow
	<* This is where we will insert the frame shape so it ends up behind the content. *>
	sz bg_idx;
	<* Add your widgets to this UI so it ends up within the frame. *>
	Ui content_ui;
	<* Styling framework: the look painted instead of the frame when it needs the framework's painter (frame allocated; null otherwise). *>
	WidgetLook* look_;
}

<*
 Begin a dynamically colored frame: reserves its background and returns a Ui for the contents.
 This is a more advanced API. Usually you want to use `Frame.show` instead. Rust: `Frame::begin`.
*>
fn FramePrepared Frame.begin(&self, Ui* ui)
{
	FramePrepared p = { .frame = *self };
	// Styling framework (null without a stylesheet): the sheet's look for this container.
	WidgetLook* look = ui.style_container(egui::container_kind_of(ui.stack_), &p.frame);
	if (look && look.is_rich()) p.look_ = look;
	p.shadow_idx = ui.painter.add_placeholder();
	p.bg_idx = ui.painter.add_placeholder();
	Rect outer = ui.available_rect_before_wrap();
	Rect inner = p.frame.inner_margin_.shrink_rect(p.frame.outer_margin_.shrink_rect(outer)).shrink(p.frame.stroke_.width);
	p.content_ui = child_ui_with_info(ui, inner, ui.placer.layout, "frame", ui_stack_info::new(FRAME).with_frame(p.frame));
	return p;
}

<* The frame's rectangle (inside the outer margin), from the contents added so far. *>
fn Rect FramePrepared.frame_rect(&self)
	=> self.frame.inner_margin_.expand_rect(self.content_ui.min_rect()).expand(self.frame.stroke_.width);

<*
 Convenience for calling `FramePrepared.allocate_space` and `FramePrepared.paint`.
 Returns the response of the outer rect, i.e. including the outer margin. Rust: `Prepared::end`.
*>
fn Response FramePrepared.end(&self, Ui* ui)
{
	Rect frame_rect = self.frame_rect();
	if (ui.is_rect_visible(frame_rect)) self.paint(&ui.painter, frame_rect);
	ui.close_menu_requested |= self.content_ui.close_menu_requested;
	return self.allocate_space(ui);
}

<*
 Allocate the space that was used by `content_ui` (contents + margins + stroke) in the parent `ui`.
 Rust: `Prepared::allocate_space`.

 This MUST be called, or the parent ui will not know how much space this widget used.
 This can be called before or after `FramePrepared.paint`.
*>
fn Response FramePrepared.allocate_space(&self, Ui* ui) => ui.allocate_rect(self.frame.outer_rect(self.content_ui.min_rect()), SENSE_HOVER);

<*
 Paint the frame (shadow and background, into the reserved placeholders). This can be called before or
 after `FramePrepared.allocate_space`. Rust: `Prepared::paint`.
*>
fn void FramePrepared.paint(&self, Painter* painter, Rect frame_rect)
{
	Frame* f = &self.frame;
	if (self.look_ && painter.ctx)
	{
		painter.set(self.bg_idx, self.look_.to_shape(frame_rect, painter.ctx, painter.ctx.frame_alloc));
		return;
	}
	if (f.shadow_.color.a > 0) painter.set(self.shadow_idx, shape::from(f.shadow_.as_shape(frame_rect, f.corner_radius_)));
	painter.set(self.bg_idx, shape::rect(frame_rect, f.corner_radius_, f.fill_, f.stroke_, INSIDE));
}

<* Show the given ui surrounded by this frame. The returned response has the rect of the entire frame, including margins. Rust: `Frame::show`. *>
fn InnerResponse Frame.show(&self, Ui* ui, UiFn add_contents, void* user = null)
{
	FramePrepared p = self.begin(ui);
	add_contents(&p.content_ui, user);
	return { user, p.end(ui) };
}

module egui::frame;
import egui, emath, ecolor, epaint;

<* No colors, no margins, no border (same as `none`). This is also the default. Rust: `Frame::new`. *>
fn Frame new() => {};
<* No colors, no margins, no border. Rust: `Frame::NONE`. *>
fn Frame none() => {};

<* For when you want to group a few widgets together within a frame (used by `Ui.group`). Rust: `Frame::group`. *>
fn Frame group(Style* style)
	=> { .inner_margin_ = margin::same(6), .corner_radius_ = style.visuals.widgets.noninteractive.corner_radius,
	     .stroke_ = style.visuals.widgets.noninteractive.bg_stroke };

<* The frame of a menu (same as `popup`). Rust: `Frame::menu`. *>
fn Frame menu(Style* style)
	=> { .inner_margin_ = style.spacing.menu_margin, .corner_radius_ = style.visuals.menu_corner_radius,
	     .shadow_ = style.visuals.popup_shadow, .fill_ = style.visuals.window_fill, .stroke_ = style.visuals.window_stroke };

<* A dark canvas to draw on (almost black background). Rust: `Frame::dark_canvas`. *>
fn Frame dark_canvas(Style* style) => canvas(style).fill(color32::from_black_alpha(250));

<* The default frame for a `Window`. Rust: `Frame::window`. *>
fn Frame window(Style* style)
	=> { .inner_margin_ = style.spacing.window_margin, .corner_radius_ = style.visuals.window_corner_radius,
	     .shadow_ = style.visuals.window_shadow, .fill_ = style.visuals.window_fill, .stroke_ = style.visuals.window_stroke };

<* Menus, combo boxes and tooltips. Rust: `Frame::popup`. *>
fn Frame popup(Style* style)
	=> { .inner_margin_ = style.spacing.menu_margin, .corner_radius_ = style.visuals.menu_corner_radius,
	     .shadow_ = style.visuals.popup_shadow, .fill_ = style.visuals.window_fill, .stroke_ = style.visuals.window_stroke };

<* The default frame of side, top and bottom panels. Rust: `Frame::side_top_panel`. *>
fn Frame side_top_panel(Style* style) => { .inner_margin_ = margin::symmetric(8, 2), .fill_ = style.visuals.panel_fill };
<* The default frame of the central panel. Rust: `Frame::central_panel`. *>
fn Frame central_panel(Style* style) => { .inner_margin_ = margin::same(8), .fill_ = style.visuals.panel_fill };

<*
 A canvas to draw on, with a border, e.g. for plots and custom painting.
 In bright mode this will be very bright, and in dark mode this will be very dark. Rust: `Frame::canvas`.
*>
fn Frame canvas(Style* style)
	=> { .inner_margin_ = margin::same(2), .corner_radius_ = style.visuals.widgets.noninteractive.corner_radius,
	     .fill_ = style.visuals.extreme_bg_color, .stroke_ = style.visuals.window_stroke };
