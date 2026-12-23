<*
 Window: a movable, collapsible, resizable floating panel with a title bar (egui/src/containers/window.rs).

   bool show_settings = true;
   window::new("Settings").open(&show_settings).resizable(true)
       .show(ctx, fn (Ui* ui, void* app) { ui.label("Window contents"); }, app);
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* `Window.resize`: returns the changed `Resize` settings (Rust: `impl Fn(Resize) -> Resize`). *>
alias ResizeMutateFn = fn Resize(Resize resize, void* user);
<* `Window.mutate`: changes the window settings in place (Rust: `impl Fn(&mut Window)`). *>
alias WindowMutateFn = fn void(Window* window, void* user);

<* `Window.show`: the window is closed. *>
excuse WINDOW_CLOSED;

<*
 Builder for a floating window which can be dragged, closed, collapsed, resized and scrolled (off by
 default). Rust: `egui::Window`.

 You can customize:
 title;
 default, minimum, maximum and/or fixed size, collapsed/expanded;
 if the window has a scroll area (off by default);
 if the window can be collapsed (minimized) to just the title bar (yes, by default);
 if there should be a close button (none by default).

 The previous rectangle used by this window can be obtained through `Memory.area_rect`.
 Note that this is NOT a native OS window. To create a new native OS window, use
 `Context.show_viewport_deferred`.
*>
struct Window
{
	String title_;  // title bar text
	Id id_;  // persistent id
	bool* open_;  // null: no close button
	Area area;  // positioning
	Vec2b has_default_size;  // per axis: was a default/fixed size set (otherwise the contents decide it)
	Resize resize_;  // size limits and which axes the user can resize (Rust: `Window::resize`)
	ScrollArea scroll_;  // which axes scroll (Rust: `Window::scroll`)
	bool collapsible_;
	bool title_bar_;
	bool default_open_;
	bool has_frame;  // is `frame_` set
	Frame frame_;
	bool has_title_frame;  // is `title_frame_` set
	Frame title_frame_;
	bool enabled_;  // widgets inside are interactive
	bool fade_in_;  // fade in when first shown
	bool fade_out_;  // fade out when closed with `open`
	bool auto_sized_;  // always as small as the contents
	WindowDrag drag_area_;  // where the user can drag to move the window
	bool has_constrain_rect;  // is `constrain_rect_` set
	Rect constrain_rect_;
	UiFn title_bar_buttons_;  // extra title-bar buttons (null: none)
	void* title_bar_buttons_user;
}

<* Where the user can drag to move a `Window`. See `Window.drag_area`. Rust: `egui::WindowDrag`. *>
enum WindowDrag : char
{
	<*
	 Window cannot be moved by dragging. `Window.movable(false)` forces this regardless of what was passed to
	 `Window.drag_area`.
	*>
	OFF,
	<*
	 The user can drag the window from anywhere on its surface. Good for touch screens, but can interfere with
	 selecting / dragging content inside the window when used with a mouse.
	*>
	ANYWHERE,
	<*
	 Only the title bar accepts the move-drag gesture. Windows without a title bar (see `Window.title_bar`)
	 silently fall back to `ANYWHERE`, otherwise they'd be unmovable.
	*>
	TITLE_BAR,
	<*
	 `ANYWHERE` when a touch screen is detected (see `InputState.has_touch_screen`); `TITLE_BAR` otherwise.
	 The recommended default.
	*>
	ON_TOUCH,
}

<* Resolve `ON_TOUCH` to either `ANYWHERE` or `TITLE_BAR` based on whether a touch screen was detected. Rust: `WindowDrag::resolve` (private). *>
fn WindowDrag WindowDrag.resolve(self, Context* ctx) @private
{
	if (self != ON_TOUCH) return self;
	return ctx.input().has_touch_screen() ? ANYWHERE : TITLE_BAR;
}

<* Persistent state of a window. *>
struct WindowState
{
	bool initialized;  // have the defaults been applied
	bool collapsed;  // only the title bar is shown
	Vec2 size;          // size of the frame's contents (title bar included) chosen by the user (resizable windows)
	float title_bar_buttons_width;  // width the extra title-bar buttons used last frame
	Vec2 title_drag;  // title-bar drag of the last frame, applied to the area before it is shown
	Vec2 last_content_size;  // size of the contents last frame (Rust: `resize::State::last_content_size`)
}

<*
 Call this to add a close-button to the window title bar. Rust: `Window::open`.

 If `*open == false`, the window will not be visible.
 If `*open == true`, the window will have a close button.
 If the close button is pressed, `*open` will be set to `false`.
*>
fn Window Window.open(self, bool* open) { self.open_ = open; return self; }
<* Assign a unique id to the window (default: from the title). Required if the title changes, or is shared with another window. Rust: `Window::id`. *>
fn Window Window.id(self, Id id) { self.id_ = id; self.area.id = id; return self; }
<* Set initial position of the window. Rust: `Window::default_pos`. *>
fn Window Window.default_pos(self, Pos2 p) { self.area = self.area.default_pos(p); return self; }
<* Sets the window position and prevents it from being dragged around. Rust: `Window::fixed_pos`. *>
fn Window Window.fixed_pos(self, Pos2 p) { self.area = self.area.fixed_pos(p); return self; }
<*
 Set current position of the window. If the window is movable it is up to you to keep track of where it moved
 to! Same as `fixed_pos` here. Rust: `Window::current_pos`.
*>
fn Window Window.current_pos(self, Pos2 p) => self.fixed_pos(p);
<*
 Set anchor and distance. Rust: `Window::anchor`.

 An anchor of `RIGHT_TOP` means "put the right-top corner of the window in the right-top corner of the
 screen". The offset is added to the position, so e.g. an offset of `{ -5.0, 5.0 }` would move the window left
 and down from the given anchor. Anchoring also makes the window immovable. It is an error to set both an
 anchor and a position.
*>
fn Window Window.anchor(self, Align2 align, Vec2 offset) { self.area = self.area.anchor(align, offset); return self; }
<*
 Where the "root" of the window is. For instance, if you set this to `RIGHT_TOP` then `Window.fixed_pos` will
 set the position of the right-top corner of the window. Default: `LEFT_TOP`. Rust: `Window::pivot`.
*>
fn Window Window.pivot(self, Align2 p) { self.area = self.area.pivot(p); return self; }
<*
 If `false` the window will be immovable. If `true`, you can move the window by dragging it. Where you can
 drag to move the window is determined by `Window.drag_area`. Rust: `Window::movable`.
*>
fn Window Window.movable(self, bool m) { self.area = self.area.movable(m); return self; }
<*
 Constrains this window to the screen (Rust: `Context::content_rect`). To change the area to constrain to,
 use `Window.constrain_to`. Default: `true`. Rust: `Window::constrain`.
*>
fn Window Window.constrain(self, bool c) { self.area = self.area.constrain(c); return self; }
<* Paint order: `order(FOREGROUND)` for a window that should always be on top. Rust: `Window::order`. *>
fn Window Window.order(self, Order o) { self.area = self.area.order(o); return self; }
<*
 Set initial size of the window. The size refers to the *outer* window size, including frame margins, stroke and
 the title bar. Rust: `Window::default_size`.
*>
fn Window Window.default_size(self, Vec2 s)
{
	self.has_default_size = vec2b::TRUE;
	self.resize_ = self.resize_.default_size(s);
	self.area = self.area.default_size(s);
	return self;
}
<* Set initial (outer) width of the window. Rust: `Window::default_width`. *>
fn Window Window.default_width(self, float w)
{
	self.has_default_size.x = true;
	self.resize_ = self.resize_.default_width(w);
	self.area = self.area.default_width(w);
	return self;
}
<* Set initial (outer) height of the window. Rust: `Window::default_height`. *>
fn Window Window.default_height(self, float h)
{
	self.has_default_size.y = true;
	self.resize_ = self.resize_.default_height(h);
	self.area = self.area.default_height(h);
	return self;
}
<*
 Set minimum size of the window, equivalent to calling both `min_width` and `min_height`. The size refers to the
 *outer* window size (frame margins, stroke and title bar included). Rust: `Window::min_size`.
*>
fn Window Window.min_size(self, Vec2 s) { self.resize_ = self.resize_.min_size(s); return self; }
<* Set minimum (outer) width of the window. Rust: `Window::min_width`. *>
fn Window Window.min_width(self, float w) { self.resize_ = self.resize_.min_width(w); return self; }
<* Set minimum (outer) height of the window. Rust: `Window::min_height`. *>
fn Window Window.min_height(self, float h) { self.resize_ = self.resize_.min_height(h); return self; }
<*
 Set maximum size of the window, equivalent to calling both `max_width` and `max_height`. The size refers to the
 *outer* window size (frame margins, stroke and title bar included). Rust: `Window::max_size`.
*>
fn Window Window.max_size(self, Vec2 s) { self.resize_ = self.resize_.max_size(s); return self; }
<* Set maximum (outer) width of the window. Rust: `Window::max_width`. *>
fn Window Window.max_width(self, float w) { self.resize_ = self.resize_.max_width(w); return self; }
<* Set maximum (outer) height of the window. Rust: `Window::max_height`. *>
fn Window Window.max_height(self, float h) { self.resize_ = self.resize_.max_height(h); return self; }
<*
 Sets the window size and prevents it from being resized by dragging its edges. The size refers to the *outer*
 window size, including the frame's inner margin, outer margin, stroke and the title bar. Rust: `Window::fixed_size`.
*>
fn Window Window.fixed_size(self, Vec2 size)
{
	self.has_default_size = vec2b::TRUE;
	self.resize_ = self.resize_.fixed_size(size);
	return self;
}
<* Set initial position and size of the window. Rust: `Window::default_rect`. *>
fn Window Window.default_rect(self, Rect rect) => self.default_pos(rect.min).default_size(rect.size());
<* Sets the window pos and size and prevents it from being moved and resized by dragging its edges. Rust: `Window::fixed_rect`. *>
fn Window Window.fixed_rect(self, Rect rect) => self.fixed_pos(rect.min).fixed_size(rect.size());
<*
 Can the user resize the window by dragging its corner? `resizable` is a `bool` (both axes) or a `Vec2b` (per axis).
 Rust: `Window::resizable(impl Into<Vec2b>)`.

 Note that even if you set this to `false` the window may still auto-resize. You can set the window to only be
 resizable in one direction, e.g. `{ true, false }` makes it only resizable in the x-direction.
 Default is `true`.
*>
macro Window Window.resizable(self, resizable)
{
	self.resize_ = self.resize_.resizable(resizable);
	return self;
}
<*
 Not resizable, just takes the size of its contents. Also disables scrolling. Text will not wrap, but will
 instead make your window width expand. Rust: `Window::auto_sized`.
*>
fn Window Window.auto_sized(self)
{
	self.resize_ = self.resize_.auto_sized();
	self.scroll_ = self.scroll_.scroll(vec2b::FALSE);
	self.auto_sized_ = true;
	return self;
}
<* Change the `Resize` settings: `resize(r, user)` returns the new ones. Rust: `Window::resize`. *>
fn Window Window.resize(self, ResizeMutateFn resize, void* user = null)
{
	self.resize_ = resize(self.resize_, user);
	return self;
}
<* Change the window settings in place: `mutate(&window, user)`. Rust: `Window::mutate`. *>
fn Window Window.mutate(self, WindowMutateFn mutate, void* user = null)
{
	mutate(&self, user);
	return self;
}
<* Can the window be collapsed by clicking on its title? (Shows a collapse button.) Rust: `Window::collapsible`. *>
fn Window Window.collapsible(self, bool c) { self.collapsible_ = c; return self; }
<* Show title bar on top of the window? If `false`, the window will not be collapsible nor have a close-button. Rust: `Window::title_bar`. *>
fn Window Window.title_bar(self, bool t) { self.title_bar_ = t; return self; }
<*
 Enable/disable horizontal/vertical scrolling (puts the contents in a `ScrollArea`). `false` by default.
 `scroll` is a `bool` (both axes) or a `Vec2b`. Rust: `Window::scroll`.
*>
macro Window Window.scroll(self, scroll)
{
	$if $Typeof(scroll)::typeid == bool::typeid:
		self.scroll_ = self.scroll_.scroll(vec2b::splat(scroll));
	$else
		self.scroll_ = self.scroll_.scroll((Vec2b)scroll);
	$endif
	return self;
}
<* Enable/disable horizontal scrolling. `false` by default. Rust: `Window::hscroll`. *>
fn Window Window.hscroll(self, bool s) { self.scroll_ = self.scroll_.hscroll(s); return self; }
<* Enable/disable vertical scrolling (useful with resizable). `false` by default. Rust: `Window::vscroll`. *>
fn Window Window.vscroll(self, bool s) { self.scroll_ = self.scroll_.vscroll(s); return self; }
<*
 Controls scrolling the window by dragging the contents with the pointer. Defaults to `ON_TOUCH`: only active
 when a touch screen is detected. See `ScrollArea.scroll_source` and `DragScroll` for more.
 Rust: `Window::drag_to_scroll`.
*>
fn Window Window.drag_to_scroll(self, DragScroll drag)
{
	self.scroll_ = self.scroll_.scroll_source({ .scroll_bar = true, .drag = drag, .mouse_wheel = true });
	return self;
}
<* Sets the `ScrollBarVisibility` of the window. Rust: `Window::scroll_bar_visibility`. *>
fn Window Window.scroll_bar_visibility(self, ScrollBarVisibility v)
{
	self.scroll_ = self.scroll_.scroll_bar_visibility(v);
	return self;
}
<* Set initial collapsed state of the window (true: uncollapsed). Rust: `Window::default_open`. *>
fn Window Window.default_open(self, bool o) { self.default_open_ = o; return self; }
<* If `false` the window will be grayed out and non-interactive. Rust: `Window::enabled`. *>
fn Window Window.enabled(self, bool e) { self.enabled_ = e; return self; }
<*
 If false, clicks go straight through to what is behind us. Can be used for semi-invisible areas that the user
 should be able to click through. Default: `true`. Rust: `Window::interactable`.
*>
fn Window Window.interactable(self, bool i) { self.area = self.area.interactable(i); return self; }
<*
 Where the user can grab the window to move it. Rust: `Window::drag_area`.

 Defaults to `ON_TOUCH`: drag anywhere on touch screens, title bar only otherwise. See `WindowDrag` for
 details. `Window.movable(false)` forces `OFF` regardless of this setting. Windows without a title bar (see
 `Window.title_bar`) fall back to `ANYWHERE`.
*>
fn Window Window.drag_area(self, WindowDrag d) { self.drag_area_ = d; return self; }
<*
 Quickly fade in the window when it first appears. Default: true. Rust: `Window::fade_in`.
*>
fn Window Window.fade_in(self, bool f) { self.fade_in_ = f; return self; }
<*
 Quickly fade out the window when it closes: keep showing it, fading out and not interactive, for a moment after
 `open` becomes false. This only works if you use `Window.open` to close the window. Default: true.
 Rust: `Window::fade_out`.
*>
fn Window Window.fade_out(self, bool f) { self.fade_out_ = f; return self; }
<* Constrain the movement of the window to the given rectangle (implies `constrain(true)`). For instance: `.constrain_to(ctx.screen_rect())`. Rust: `Window::constrain_to`. *>
fn Window Window.constrain_to(self, Rect rect)
{
	self.has_constrain_rect = true;
	self.constrain_rect_ = rect;
	self.area = self.area.constrain(true);
	return self;
}
<* Change the background color, margins, etc. of the title (default: the window frame, painting nothing extra). Rust: `Window::title_frame`. *>
fn Window Window.title_frame(self, Frame f) { self.has_title_frame = true; self.title_frame_ = f; return self; }
<* Change the background color, margins, etc. (replaces the default frame). Rust: `Window::frame`. *>
fn Window Window.frame(self, Frame f) { self.has_frame = true; self.frame_ = f; return self; }

<*
 Extra buttons in the title bar, left of the close button ✕ (an extension: Rust's
 `egui::Window` has no such hook). `add_buttons` is called every frame with a
 right-to-left Ui spanning the title bar, so the first widget added is the rightmost:

   window::new("Gallery").open(&open)
       .title_bar_buttons(fn (Ui* ui, void* user) { egui::global_theme_preference_switch(ui); })
       .show(ctx, &gallery_ui, app);

 Widgets in it use the title's text style (HEADING). The title bar is widened by the width
 the buttons used on the previous frame.
*>
fn Window Window.title_bar_buttons(self, UiFn add_buttons, void* user = null)
{
	self.title_bar_buttons_ = add_buttons;
	self.title_bar_buttons_user = user;
	return self;
}

<* What a window closure needs, passed through Area.show's user pointer. *>
struct WindowCall @private
{
	Window* window;
	UiFn add_contents;
	void* user;
	float opacity;  // fade in/out
	bool title_drag;  // the title bar moves the window
}

<*
 Show the window. The result covers the whole window; its `inner` is `user`. Rust: `Window::show`.

 Returns `WINDOW_CLOSED` if the window is not open (if `Window.open` was given a `false` flag). A collapsed
 window still returns a result; `add_contents` is just not called.
 @return? WINDOW_CLOSED : "the window's `open` flag is false (and it has faded out), so nothing was shown (Rust returns `None`)"
*>
fn InnerResponse? Window.show(&self, Context* ctx, UiFn add_contents, void* user = null) @maydiscard
{
	bool is_open = !self.open_ || *self.open_ || ctx.memory().everything_is_visible();
	Id fade_id = self.id_.with("fade-out");
	float opacity = 1.0f;
	if (self.fade_out_)
	{
		opacity = ctx.animate_bool_with_easing(fade_id, is_open, &easing::cubic_out);
		if (opacity <= 0.0f) return WINDOW_CLOSED~;
	}
	else if (!is_open)
	{
		return WINDOW_CLOSED~;
	}
	Area area = self.area;
	bool is_new = ctx.memory().areas.get(area.id) == null;
	if (self.fade_in_)
	{
		Id fade_in_id = self.id_.with("fade-in");
		if (is_new) ctx.animate_bool(fade_in_id, false);  // start from transparent
		opacity *= ctx.animate_bool_with_easing(fade_in_id, true, &easing::cubic_out);
	}
	if (!area.has_default_pos && !area.has_fixed_pos && !area.has_anchor)
	{
		// Cascade new windows so they don't all stack on top of each other.
		float n = (float)(ctx.memory().areas.order.len() % 10);
		area = area.default_pos(ctx.screen_rect().min + (Vec2){ 40 + 24 * n, 60 + 24 * n });
	}

	// Window.movable(false) and WindowDrag.OFF both mean "cannot be moved by dragging". Without a title bar,
	// TITLE_BAR would leave the window unmovable, so it falls back to ANYWHERE.
	WindowDrag drag = OFF;
	if (area.movable_ && self.drag_area_ != OFF) drag = self.title_bar_ ? self.drag_area_.resolve(ctx) : ANYWHERE;
	if (drag != ANYWHERE) area = area.movable(false);
	if (!is_open) area = area.interactable(false);  // fading out

	// Apply last frame's title-bar drag before the area loads its state (Rust does the same).
	WindowState* ws = ctx.memory().data.get_or_default(self.id_.with("__window"), WindowState);
	if (AreaState* st = ctx.memory().areas.get(area.id))
	{
		st.pivot_pos += ws.title_drag;
		if (self.has_constrain_rect && st.has_size)
		{
			Rect c = self.constrain_rect_;
			st.pivot_pos = math::max(math::min(st.pivot_pos, c.max - st.size), c.min);
		}
	}
	ws.title_drag = vec2::ZERO;

	// The info goes to the area's move widget, the accessibility parent of the area's Ui.
	area = area.with_widget_info(widget_info::labeled(WINDOW, true, self.title_));
	WindowCall call = { self, add_contents, user, opacity, drag == TITLE_BAR };
	InnerResponse r = area.show(ctx, fn (Ui* ui, void* data) {
		WindowCall* c = data;
		if (c.opacity < 1.0f) ui.set_opacity(ui.painter.opacity * c.opacity);
		c.window.show_frame(ui, c.add_contents, c.user, c.title_drag);
	}, &call);
	return { user, r.response };
}

<* Internal: frame, title bar, contents and resize grip (painted and interacted with here, so it covers Rust's `ResizeInteraction` for this port). *>
fn void Window.show_frame(&self, Ui* ui, UiFn add_contents, void* user, bool title_drag) @private
{
	Context* ctx = ui.ctx;
	WindowState* ws = ctx.memory().data.get_or_default(self.id_.with("__window"), WindowState);
	Frame wf = self.has_frame ? self.frame_ : frame::window(&ui.style);
	// The min/max/default/fixed sizes set on the window are its *outer* size (frame margins, stroke and title bar
	// included), like Rust's. Here `ws.size` is the size of the frame's contents (title bar included), so convert:
	// first keep the window within the constrain rect, then subtract the frame margins (Rust: `Window::show_dyn`).
	Resize outer = self.resize_;
	Resize* rs = &outer;
	Vec2b resizable = rs.resizable_;
	bool fixed = rs.min_size_ == rs.max_size_;
	bool has_max_width = math::is_finite(rs.max_size_.x);   // set by the user (not just the constrain rect)
	bool has_max_height = math::is_finite(rs.max_size_.y);
	{
		Rect constrain_rect = self.has_constrain_rect ? self.constrain_rect_
		                    : self.area.has_constrain_rect ? self.area.constrain_rect_ : ctx.content_rect();
		rs.max_size_ = math::min(rs.max_size_, constrain_rect.size());
		Vec2 frame_margin = wf.total_margin_sum();
		rs.min_size_ = math::max(rs.min_size_ - frame_margin, vec2::ZERO);
		rs.max_size_ = math::max(rs.max_size_ - frame_margin, vec2::ZERO);
		rs.default_size_ = math::max(rs.default_size_ - frame_margin, vec2::ZERO);
	}
	if (!ws.initialized)
	{
		ws.initialized = true;
		ws.collapsed = !self.default_open_;
		ws.size = vec2::ZERO;
		for (int d = 0; d < 2; d++)
		{
			if (self.has_default_size[d] && math::is_finite(rs.default_size_[d])) ws.size[d] = rs.default_size_[d];
		}
	}
	if (self.auto_sized_) ws.size = vec2::ZERO;
	if (!self.is_being_resized(ctx))
	{
		// Rust `Resize::begin`: while not being resized, auto-expand to include the size of the contents last frame.
		for (int d = 0; d < 2; d++)
		{
			if (ws.size[d] > 0) ws.size[d] = math::max(ws.size[d], ws.last_content_size[d]);
		}
	}
	if (fixed && math::is_finite(rs.max_size_.x)) ws.size = rs.max_size_;
	// Respect min and max size (a zero component means "fit the contents").
	for (int d = 0; d < 2; d++)
	{
		if (ws.size[d] > 0) ws.size[d] = math::clamp(ws.size[d], rs.min_size_[d], rs.max_size_[d]);
	}
	bool collapsed = self.collapsible_ && ws.collapsed;
	FramePrepared fp = wf.begin(ui);
	Ui* cu = &fp.content_ui;
	Spacing* spacing = &ui.style.spacing;
	if (!self.enabled_) cu.disable();

	// Width: user-chosen (resizable), default or fixed; otherwise the contents decide.
	if (ws.size.x > 0)
	{
		cu.set_min_width(ws.size.x);
		cu.set_max_width(ws.size.x);
	}
	else if (has_max_width)
	{
		cu.set_max_width(rs.max_size_.x);
	}
	if (rs.min_size_.x > 0) cu.set_min_width(rs.min_size_.x);
	// Height: as in Rust's `Resize`, the contents get the chosen height as their max size (title bar included here),
	// not the area's, so contents that fill `available_size()` take the window's size and follow its resizes.
	// Set from the top (`set_max_height` would follow the layout's vertical align and may centre it).
	if (ws.size.y > 0)
	{
		float top = cu.min_rect().min.y;
		cu.placer.region.max_rect.min.y = top;
		cu.placer.region.max_rect.max.y = top + ws.size.y;
	}

	// Title bar: reserve a row now, paint it once the final width is known.
	Rect title_rect = rect::NOTHING;
	Galley* title_galley = null;
	if (self.title_bar_)
	{
		TextWrapMode extend = EXTEND;
		FontSelection title_font = font_selection::from_style(HEADING);
		// Styling framework (null without a stylesheet): the title's font.
		if (StyleProps* sp = cu.style_props(WINDOW_TITLE))
		{
			if (sp.has_font()) title_font = font_selection::from_font_id(sp.font_or(cu.style.text_style_font(HEADING)));
		}
		title_galley = widget_text::from_str(self.title_).into_galley(cu, &extend, float::inf, title_font);
		float h = math::max(title_galley.size().y, spacing.interact_size.y);
		// The title is centered: reserve the wider side's buttons on both sides.
		float left = self.collapsible_ ? spacing.icon_width + spacing.item_spacing.x : 0.0f;
		float right = self.open_ ? spacing.icon_width + spacing.item_spacing.x : 0.0f;
		if (self.title_bar_buttons_) right += ws.title_bar_buttons_width + spacing.item_spacing.x;
		float w = title_galley.size().x + 2.0f * math::max(left, right);
		title_rect = cu.allocate_space({ w, h });
	}

	if (!collapsed)
	{
		if (self.title_bar_) cu.add_space(spacing.item_spacing.y);
		float top = cu.cursor().min.y;
		if (self.scroll_.is_any_scroll_enabled())
		{
			float used_h = top - cu.min_rect().min.y;
			float max_h = ws.size.y > 0 ? ws.size.y - used_h : (has_max_height ? rs.max_size_.y - used_h : 400.0f);
			ScrollArea sa = self.scroll_.max_height(math::max(max_h, 32.0f)).auto_shrink(true, true);
			if (ws.size.x > 0) sa = sa.max_width(ws.size.x);
			sa.show(cu, add_contents, user);
		}
		else
		{
			add_contents(cu, user);
		}
		if (ws.size.y > 0) cu.set_min_height(ws.size.y);
		if (rs.min_size_.y > 0) cu.set_min_height(rs.min_size_.y);
	}

	Rect frame_rect = fp.frame_rect();
	Rect content_rect = cu.min_rect();
	if (!collapsed) ws.last_content_size = content_rect.size();

	// Paint and interact with the title bar.
	if (self.title_bar_)
	{
		title_rect = title_rect.with_max_x(content_rect.max.x);
		// The title bar's own background, from the top of the window frame to the separator line.
		Frame tf = self.has_title_frame ? self.title_frame_ : (Frame){};
		float bottom = collapsed ? frame_rect.max.y : title_rect.max.y + spacing.item_spacing.y * 0.5f;
		Rect bar = frame_rect.with_max_y(bottom).shrink(wf.stroke_.width);
		// Styling framework: with a stylesheet the bar is painted once its look is known (`window_title`).
		bool styled = ctx.has_style_sheet();
		sz bar_idx = styled ? ui.painter.add_placeholder() : 0;
		if (self.has_title_frame && !styled) ui.painter.rect(bar, tf.corner_radius_, tf.fill_, tf.stroke_, INSIDE);
		WidgetLook* title_look = self.title_bar_ui(cu, ws, title_rect, title_galley, collapsed, title_drag, &tf);
		if (title_look)
		{
			if (!title_look.props.is_empty() && title_look.has_box())
			{
				ui.painter.set(bar_idx, title_look.to_shape(bar, ctx, ui.frame_mem()));
			}
			else if (self.has_title_frame)
			{
				ui.painter.set(bar_idx, shape::rect(bar, tf.corner_radius_, tf.fill_, tf.stroke_, INSIDE));
			}
		}
		// The line under the title (a `window_title` border-bottom is painted by the bar's look instead).
		bool look_line = title_look && (title_look.props.has(BORDER_BOTTOM_WIDTH) || title_look.props.has(BORDER_BOTTOM_COLOR));
		if (!collapsed && !look_line)
		{
			float y = title_rect.max.y + spacing.item_spacing.y * 0.5f;
			Painter p = cu.painter;
			p.hline(frame_rect.x_range().shrink(wf.stroke_.width), p.round_to_pixel(y), ui.style.visuals.widgets.noninteractive.bg_stroke);
		}
	}

	// Resize grip in the lower right corner.
	if (resizable.any_() && !collapsed && !self.auto_sized_)
	{
		// The edges and the other corners first, so the corner grip (interacted with later) wins where they overlap.
		self.edge_resize_ui(ui, ws, rs, frame_rect, resizable);
		float corner = ui.style.visuals.resize_corner_size;
		Rect grip = rect::from_min_max(frame_rect.max - vec2::splat(corner), frame_rect.max);
		// Not focusable (Rust: `Sense::DRAG`, not `Sense::drag()`), named for screen readers and the harness.
		Response r = cu.interact(grip.expand(2.0f), self.id_.with("__resize"), { .drag = true });
		r.widget_info_of(widget_info::labeled(SPLITTER, true, "Resize window bottom-right corner"));
		if (r.hovered() || r.dragged()) ctx.set_cursor_icon(resizable.x && resizable.y ? RESIZE_NW_SE
		                                                  : resizable.x ? RESIZE_HORIZONTAL : RESIZE_VERTICAL);
		if (r.drag_started() || ws.size.x <= 0)
		{
			ws.size = { math::max(ws.size.x, content_rect.width()), math::max(ws.size.y, content_rect.height()) };
		}
		if (r.dragged())
		{
			Vec2 delta = ctx.input().pointer.delta;
			if (!resizable.x) delta.x = 0;
			if (!resizable.y) delta.y = 0;
			ws.size += delta;
			ws.size = math::max(ws.size, math::max(rs.min_size_, (Vec2){ 32, 32 }));
			ws.size = math::min(ws.size, rs.max_size_);
			// The contents were laid out at the old size: don't let the auto-expand of the next pass undo the resize
			// (Rust: the requested size wins over `last_content_size`).
			ws.last_content_size = math::min(ws.last_content_size, ws.size);
		}
		Stroke st = ui.style.visuals.widgets.style(&r).fg_stroke;
		st.width = 1.0f;
		// Styling framework (null without a stylesheet): `resize_grip`'s lines and box.
		WidgetVisuals gv = { .fg_stroke = st };
		if (WidgetLook* look = cu.style_widget(RESIZE_GRIP, &r, &gv))
		{
			cu.paint_look(look, grip);
			st = gv.fg_stroke;
		}
		for (int i = 1; i <= 3; i++)
		{
			float d = corner * (float)i / 3.0f;
			Pos2 a = { frame_rect.max.x - 2.0f, frame_rect.max.y - d - 2.0f };
			Pos2 b = { frame_rect.max.x - d - 2.0f, frame_rect.max.y - 2.0f };
			ui.painter.line_segment(a, b, st);
		}
	}
	fp.end(ui);
}

<* Internal: is the resize corner or one of the resize edges held or dragged (with this pass's input)? *>
fn bool Window.is_being_resized(&self, Context* ctx) @private
{
	foreach (salt : (String[]){ "__resize", "__resize_left", "__resize_top", "__resize_right", "__resize_bottom",
	                            "__resize_right_top", "__resize_left_bottom", "__resize_left_top" })
	{
		if (try r = ctx.read_response(self.id_.with(salt)) && (r.dragged() || r.is_pointer_button_down_on())) return true;
	}
	return false;
}

<* A resize handle of `Window.edge_resize_ui`: which side it moves on each axis (-1: min, 1: max, 0: none). *>
struct WindowResizeHandle @private
{
	String salt;
	String name;
	int[<2>] side;
}

<*
 Internal: resize the window by dragging one of its four edges or the top-left, top-right and bottom-left corners
 (the bottom-right corner is the grip of `Window.show_frame`): the dragged edge follows the pointer, the opposite one
 stays put (dragging the left or top edge also moves the window, next frame, through `WindowState.title_drag`).
 Every handle is a named `SPLITTER`, so a screen reader can tell them apart and the harness' accessibility check is
 satisfied. Rust: `do_resize_interaction` / `resize_response`.
*>
fn void Window.edge_resize_ui(&self, Ui* ui, WindowState* ws, Resize* rs, Rect frame_rect, Vec2b resizable) @private
{
	Context* ctx = ui.ctx;
	float grab = ui.style.interaction.resize_grab_radius_side;
	float corner_grab = ui.style.interaction.resize_grab_radius_corner;
	Vec2 min_size = math::max(rs.min_size_, (Vec2){ 32, 32 });
	Pos2? pointer = ctx.input().pointer.latest_pos();
	// Sides first, so that the corners (interacted with later) are on top, covering the sides.
	WindowResizeHandle[7] handles = {
		{ "__resize_left", "Resize window left edge", { -1, 0 } },
		{ "__resize_top", "Resize window top edge", { 0, -1 } },
		{ "__resize_right", "Resize window right edge", { 1, 0 } },
		{ "__resize_bottom", "Resize window bottom edge", { 0, 1 } },
		{ "__resize_right_top", "Resize window top-right corner", { 1, -1 } },
		{ "__resize_left_bottom", "Resize window bottom-left corner", { -1, 1 } },
		{ "__resize_left_top", "Resize window top-left corner", { -1, -1 } },
	};
	foreach (&h : handles)
	{
		bool is_corner = h.side.x != 0 && h.side.y != 0;
		// A corner is there if either of its sides can be resized (it then resizes only those).
		bool has_handle = (h.side.x != 0 && resizable.x) || (h.side.y != 0 && resizable.y);
		if (!has_handle) continue;
		Rect handle_rect;
		if (is_corner)
		{
			Pos2 c = { h.side.x < 0 ? frame_rect.min.x : frame_rect.max.x, h.side.y < 0 ? frame_rect.min.y : frame_rect.max.y };
			handle_rect = rect::from_center_size(c, vec2::splat(2.0f * corner_grab));
		}
		else
		{
			int axis = h.side.x != 0 ? 0 : 1;
			handle_rect = frame_rect;
			float v = h.side[axis] > 0 ? frame_rect.max[axis] : frame_rect.min[axis];
			handle_rect.min[axis] = v - grab;
			handle_rect.max[axis] = v + grab;
		}
		// Not focusable (Rust: `Sense::DRAG`, not `Sense::drag()`).
		Response r = ui.interact(handle_rect, self.id_.with(h.salt), { .drag = true });
		r.widget_info_of(widget_info::labeled(SPLITTER, true, h.name));
		if (r.hovered() || r.dragged())
		{
			CursorIcon icon = !is_corner ? (h.side.x != 0 ? RESIZE_HORIZONTAL : RESIZE_VERTICAL)
			                : !(resizable.x && resizable.y) ? (resizable.x ? RESIZE_HORIZONTAL : RESIZE_VERTICAL)
			                : h.side.x == h.side.y ? RESIZE_NW_SE : RESIZE_NE_SW;
			ctx.set_cursor_icon(icon);
		}
		if (!r.dragged()) continue;
		for (int axis = 0; axis < 2; axis++)
		{
			if (h.side[axis] == 0 || !resizable[axis]) continue;
			bool is_max = h.side[axis] > 0;
			// How far the edge moves: an edge follows the pointer, a corner (grabbed anywhere in its square) its motion.
			float delta = ctx.input().pointer.delta[axis];
			if (!is_corner)
			{
				Pos2? p = pointer;
				if (catch p) continue;
				delta = p[axis] - (is_max ? frame_rect.max[axis] : frame_rect.min[axis]);
			}
			float new_size = ws.size[axis] + (is_max ? delta : -delta);
			new_size = math::clamp(new_size, min_size[axis], math::max(rs.max_size_[axis], min_size[axis]));
			float change = new_size - ws.size[axis];
			ws.size[axis] = new_size;
			ws.last_content_size[axis] = math::min(ws.last_content_size[axis], new_size);  // see the corner grip
			if (!is_max) ws.title_drag[axis] -= change;  // keep the opposite edge in place
		}
	}
}

<*
 Internal: show the window title bar: paint it and handle collapse/close. The close button is just an `X`
 painted with the foreground stroke. Rust: `title_ui` and `close_button` (private).
*>
fn WidgetLook* Window.title_bar_ui(&self, Ui* ui, WindowState* ws, Rect title_rect, Galley* title_galley, bool collapsed, bool title_drag, Frame* title_frame) @private
{
	Spacing* spacing = &ui.style.spacing;
	float x = title_rect.min.x;
	float icon = spacing.icon_width;
	if (self.collapsible_)
	{
		Rect r = rect::from_center_size({ x + icon * 0.5f, title_rect.center().y }, vec2::splat(icon));
		Response resp = ui.interact(r, self.id_.with("__collapse"), SENSE_CLICK);
		resp.widget_info_of(widget_info::labeled(BUTTON, ui.is_enabled(), ws.collapsed ? "Show" : "Hide"));
		if (resp.clicked()) ws.collapsed = !ws.collapsed;
		float openness = ui.ctx.animate_bool(self.id_.with("__collapse_anim"), !ws.collapsed);
		Color32 icon_color = ui.style.interact(&resp).fg_stroke.color;
		// Styling framework (null without a stylesheet): `window_button.collapse`.
		WidgetVisuals bv = window_button_visuals(ui, &resp);
		if (WidgetLook* look = ui.style_widget(WINDOW_BUTTON, &resp, &bv, (ClassName[]){ "collapse" }, { .open = !ws.collapsed }))
		{
			ui.paint_look(look, r.expand(bv.expansion));
			icon_color = bv.fg_stroke.color;
		}
		paint_collapse_icon(&ui.painter, r, openness, icon_color);
		x += icon + spacing.item_spacing.x;
	}
	// Centered like Rust's title bar, but never under the collapse button.
	float text_x = math::max(x, title_rect.center().x - title_galley.size().x * 0.5f);
	Pos2 text_pos = { text_x, title_rect.center().y - title_galley.size().y * 0.5f };

	// Double-click the title to collapse.
	Response bar = ui.interact(title_rect, self.id_.with("__title"), title_drag ? SENSE_CLICK_AND_DRAG : SENSE_CLICK);
	// Styling framework (null without a stylesheet): `window_title`, over the title frame (the caller paints its box).
	WidgetVisuals tv = {
		.bg_fill = title_frame.fill_, .weak_bg_fill = title_frame.fill_, .bg_stroke = title_frame.stroke_,
		.corner_radius = title_frame.corner_radius_, .fg_stroke = { 1.0f, ui.style.visuals.text_color() },
	};
	WidgetLook* title_look = ui.style_widget(WINDOW_TITLE, &bar, &tv);
	ui.painter.galley(text_pos, title_galley, tv.fg_stroke.color);
	if (self.collapsible_ && bar.double_clicked()) ws.collapsed = !ws.collapsed;
	// Move the window by its title bar (applied by `Window.show` next frame, before the area is laid out).
	if (title_drag && bar.dragged())
	{
		ws.title_drag += ui.ctx.input().pointer.delta;
		ui.ctx.set_cursor_icon(GRABBING);
		ui.ctx.request_repaint();
	}

	if (self.open_)
	{
		Rect r = rect::from_center_size({ title_rect.max.x - icon * 0.5f, title_rect.center().y }, vec2::splat(icon));
		Response close = ui.interact(r, self.id_.with("__close"), SENSE_CLICK);
		close.widget_info_of(widget_info::labeled(BUTTON, ui.is_enabled(), "Close window"));
		WidgetVisuals v = ui.style.interact(&close);
		// Styling framework (null without a stylesheet): `window_button.close`.
		WidgetVisuals bv = window_button_visuals(ui, &close);
		if (WidgetLook* look = ui.style_widget(WINDOW_BUTTON, &close, &bv, (ClassName[]){ "close" }))
		{
			ui.paint_look(look, r.expand(bv.expansion));
			v.fg_stroke = bv.fg_stroke;
			v.expansion = bv.expansion;
		}
		Rect cross = r.shrink(2.0f).expand(v.expansion);
		Stroke s = v.fg_stroke;
		ui.painter.line_segment(cross.left_top(), cross.right_bottom(), s);
		ui.painter.line_segment(cross.right_top(), cross.left_bottom(), s);
		if (close.clicked()) *self.open_ = false;
	}

	if (self.title_bar_buttons_)
	{
		float max_x = title_rect.max.x;
		if (self.open_) max_x -= icon + spacing.item_spacing.x;
		Rect buttons_rect = rect::from_min_max({ x, title_rect.min.y }, { max_x, title_rect.max.y });
		Ui buttons = ui.new_child_at(buttons_rect, layout::right_to_left(CENTER), "__title_bar_buttons");
		// Icons in the title bar match the title's size.
		buttons.style.override_text_style = HEADING;
		buttons.style.has_override_text_style = true;
		self.title_bar_buttons_(&buttons, self.title_bar_buttons_user);
		float used = buttons.min_rect().width();
		if (used != ws.title_bar_buttons_width)
		{
			ws.title_bar_buttons_width = used;
			ui.ctx.request_repaint();   // the title bar width depends on it
		}
	}
	return title_look;
}

<* The base of a title-bar button's look: egui paints only its icon (no box), with the interaction's stroke. *>
fn WidgetVisuals window_button_visuals(Ui* ui, Response* response) @private
{
	WidgetVisuals v = ui.style.interact(response);
	return { .fg_stroke = v.fg_stroke, .corner_radius = v.corner_radius, .expansion = v.expansion };
}

<*
 The triangle of a collapsing header/window: pointing right when closed, down when open. Rust: `paint_default_icon`.
*>
fn void paint_collapse_icon(Painter* painter, Rect rect, float openness, Color32 color)
{
	Rect r = rect::from_center_size(rect.center(), vec2::splat(rect.width() * 0.75f)).expand(0.0f);
	float angle = (openness - 1.0f) * (float)math::PI * 0.5f;   // -90° (right) .. 0° (down)
	Pos2[3] pts = { { r.min.x, r.min.y }, { r.max.x, r.min.y }, { r.center().x, r.max.y } };
	Pos2 c = r.center();
	float cs = math::cos(angle);
	float sn = math::sin(angle);
	Pos2[] out = alloc::new_array(painter.ctx.frame_alloc, Pos2, 3);
	foreach (i, p : pts)
	{
		Vec2 d = p - c;
		out[i] = c + (Vec2){ d.x * cs - d.y * sn, d.x * sn + d.y * cs };
	}
	painter.convex_polygon(out, color, epaint::STROKE_NONE);
}

module egui::window;
import egui, emath;

<*
 A window with this title. The window title is used as a unique `Id` and must be unique, and should not change.
 This is true even if you disable the title bar with `.title_bar(false)`. If you need a changing title, you
 must call `Window.id` with a fixed id. Rust: `Window::new(title)`.
*>
fn Window new(String title)
{
	Id id = id::new(title);
	return { .title_ = title, .id_ = id, .area = area::new(id).kind(WINDOW), .collapsible_ = true, .title_bar_ = true,
	         .default_open_ = true, .enabled_ = true, .drag_area_ = ON_TOUCH, .fade_in_ = true, .fade_out_ = true,
	         .resize_ = resize::default_().with_stroke(false).min_size({ 0, 0 }).default_size({ 340, 420 }),
	         .scroll_ = scroll_area::new(false, false) };
}

<*
 Construct a `Window` that follows the given viewport's settings: title (or app id), id, inner size, min/max size, resizable,
 title bar (decorations and title shown) and collapsible (minimize button). Rust: `Window::from_viewport`.
*>
fn Window from_viewport(ViewportId id, ViewportBuilder viewport)
{
	String title = viewport.has_title ? viewport.title : viewport.has_app_id ? viewport.app_id : "";
	Window window = new(title).id(id::from_int((ulong)id));
	if (viewport.has_inner_size) window = window.default_size(viewport.inner_size);
	if (viewport.has_min_inner_size) window = window.min_size(viewport.min_inner_size);
	if (viewport.has_max_inner_size) window = window.max_size(viewport.max_inner_size);
	if (viewport.has_resizable) window = window.resizable(viewport.resizable);
	bool decorations = !viewport.has_decorations || viewport.decorations;
	bool title_shown = !viewport.has_title_shown || viewport.title_shown;
	window = window.title_bar(decorations && title_shown);
	window = window.collapsible(!viewport.has_minimize_button || viewport.minimize_button);
	return window;
}
