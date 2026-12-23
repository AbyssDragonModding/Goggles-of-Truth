<*
 ScrollArea: show more contents than fit, with scroll bars, mouse-wheel and drag scrolling
 (egui/src/containers/scroll_area.rs). Kinetic scrolling and rubber-banding use scroll_physics.c3.

   scroll_area::vertical().max_height(200).show(ui, fn (Ui* ui, void* d) {
       for (int i = 0; i < 100; i++) ui.labelf("Line %d", i);
   });

   // Only lay out the visible rows of a long list:
   scroll_area::vertical().show_rows(ui, row_height, 10_000, fn (Ui* ui, usz start, usz end, void* d) {
       for (usz i = start; i < end; i++) ui.labelf("Row %d", i);
   });
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* The contents of a ScrollArea that wants to know the visible part: `viewport` is in content coordinates (0,0 = top-left of the contents). Rust: `FnOnce(&mut Ui, Rect) -> R`. *>
alias ScrollViewportFn = fn void(Ui* ui, Rect viewport, void* user);
<* The contents of `ScrollArea.show_rows`: add the rows `row_start..row_end`. Rust: `FnOnce(&mut Ui, Range<usize>) -> R`. *>
alias ScrollRowsFn = fn void(Ui* ui, usz row_start, usz row_end, void* user);

<*
 Add vertical and/or horizontal scrolling to a contained `Ui`. Rust: `egui::ScrollArea`.

 By default, scroll bars only show up when needed, i.e. when the contents is larger than the container.
 This is controlled by `ScrollArea.scroll_bar_visibility`.

 There are two flavors of scroll areas: solid and floating. Solid scroll bars use up space, reducing the
 amount of space available to the contents. Floating scroll bars float on top of the contents, covering it.
 You can change the scroll style by changing `Spacing.scroll`.

 Coordinate system:
 content: size of contents (generally large; that's why we want scroll bars).
 outer: size of scroll area including scroll bar(s).
 inner: excluding scroll bar(s). The area we clip the contents to. Includes `content_margin`.
 If the floating scroll bars setting is turned on then `inner == outer`.

 You can scroll to an element using `Response.scroll_to_me`, `Ui.scroll_to_cursor` and `Ui.scroll_to_rect`.
 If you want to allow zooming, use `Scene`.
*>
struct ScrollArea
{
	<* Do we have horizontal/vertical scrolling enabled? (x, y) (Rust: `direction_enabled`) *>
	Vec2b scroll_;
	Vec2b auto_shrink_;  // shrink to the contents on this axis
	Vec2 max_size_;  // largest outer size
	Vec2 min_scrolled_size_;  // smallest size of a scrolling axis
	ScrollBarVisibility scroll_bar_visibility_;  // when to show the bars
	bool has_scroll_bar_rect;  // is `scroll_bar_rect_` set
	Rect scroll_bar_rect_;  // place the bars along the edges of this rect instead of the inner rect
	bool has_id_salt;  // is `id_salt_` set
	String id_salt_;
	Vec2b has_offset;  // is `offset_` forced this frame, per axis
	Vec2 offset_;
	bool has_on_hover_cursor;  // is `on_hover_cursor_` set
	CursorIcon on_hover_cursor_;  // cursor while hovering drag-scrollable contents
	bool has_on_drag_cursor;  // is `on_drag_cursor_` set
	CursorIcon on_drag_cursor_;  // cursor while drag-scrolling the contents
	ScrollSource scroll_source_;  // what can scroll the area
	Vec2 wheel_scroll_multiplier_;  // scale of mouse-wheel scrolling, per axis
	bool has_content_margin;  // is `content_margin_` set (else: `Spacing.scroll.content_margin`)
	Margin content_margin_;
	<*
	 If true for vertical or horizontal, the scroll wheel will stick to the end position until the user
	 manually changes position. It will become true again once the scroll handle makes contact with the end.
	*>
	Vec2b stick_to_end_;
	<* If false, `scroll_to_*` functions will not be animated (default true). *>
	bool animated_;
}

<*
 Indicate whether the horizontal and vertical scroll bars must be always visible, hidden or visible when
 needed. Rust: `egui::scroll_area::ScrollBarVisibility`.
*>
enum ScrollBarVisibility : char
{
	<* Show scroll bars only when the content size exceeds the container, i.e. when there is any need to scroll. This is the default. *>
	VISIBLE_WHEN_NEEDED,
	<*
	 Hide scroll bar even if they are needed. You can still scroll, with the scroll-wheel and by dragging the
	 contents, but there is no visual indication of how far you have scrolled.
	*>
	ALWAYS_HIDDEN,
	<* Always show the scroll bar, even if the contents fit in the container and there is no need to scroll. *>
	ALWAYS_VISIBLE,
}

<* When `ScrollArea` should let the user scroll by dragging the content. Rust: `egui::scroll_area::DragScroll`. *>
enum DragScroll : char
{
	<* Only allow drag-to-scroll when a touch screen is detected (see `InputState.has_touch_screen`). The recommended default. *>
	ON_TOUCH,
	<* Never scroll on pointer drag. *>
	NEVER,
	<* Always allow drag-to-scroll, even with a mouse. *>
	ALWAYS,
}

<*
 Whether drag-to-scroll is currently active. Checks if we have a touch screen (via
 `InputState.has_touch_screen`) when `self` is `ON_TOUCH`. Rust: `DragScroll::enabled`.
*>
fn bool DragScroll.enabled(self, Context* ctx)
{
	switch (self)
	{
		case NEVER: return false;
		case ON_TOUCH: return ctx.input().has_touch_screen();
		case ALWAYS: return true;
	}
}

<* Combine two settings, picking the more permissive one: `ALWAYS` > `ON_TOUCH` > `NEVER`. Rust: `impl BitOr for DragScroll`. *>
fn DragScroll DragScroll.or(self, DragScroll rhs) @operator(|)
{
	if (self == ALWAYS || rhs == ALWAYS) return ALWAYS;
	if (self == ON_TOUCH || rhs == ON_TOUCH) return ON_TOUCH;
	return NEVER;
}

<* What is the source of scrolling for a `ScrollArea`. Rust: `egui::scroll_area::ScrollSource`. *>
struct ScrollSource
{
	<*
	 Scroll the area by dragging a scroll bar. By default the scroll bars remain visible to show current
	 position. To hide them use `ScrollArea.scroll_bar_visibility`.
	*>
	bool scroll_bar;
	<*
	 Scroll the area by dragging the contents. Defaults to `ON_TOUCH`: only active when a touch screen is
	 detected. Set to `ALWAYS` to force it on, or `NEVER` to disable.
	*>
	DragScroll drag;
	<* Scroll the area by scrolling (or shift scrolling) the mouse wheel with the mouse cursor over the `ScrollArea`. *>
	bool mouse_wheel;
}

<* Is everything disabled (only code can scroll the area)? Rust: `ScrollSource::is_none`. *>
fn bool ScrollSource.is_none(&self) => !self.scroll_bar && self.drag == NEVER && !self.mouse_wheel;
<* Is anything enabled? Rust: `ScrollSource::any`. *>
fn bool ScrollSource.any_(&self) => self.scroll_bar || self.drag != NEVER || self.mouse_wheel;
<* Is everything enabled (dragging even with a mouse)? Rust: `ScrollSource::is_all`. *>
fn bool ScrollSource.is_all(&self) => self.scroll_bar && self.drag == ALWAYS && self.mouse_wheel;
<* Both sources combined. Rust: `impl BitOr for ScrollSource` (and `Add`). *>
fn ScrollSource ScrollSource.or(self, ScrollSource rhs) @operator(|)
	=> { self.scroll_bar || rhs.scroll_bar, self.drag | rhs.drag, self.mouse_wheel || rhs.mouse_wheel };
<* Both sources combined. Rust: `impl Add for ScrollSource`. *>
fn ScrollSource ScrollSource.add(self, ScrollSource rhs) @operator(+) => self | rhs;
<* Equality. Rust: `PartialEq for ScrollSource`. *>
fn bool ScrollSource.eq(self, ScrollSource rhs) @operator(==)
	=> self.scroll_bar == rhs.scroll_bar && self.drag == rhs.drag && self.mouse_wheel == rhs.mouse_wheel;

<* Where `Ui.scroll_to_rect` asked to scroll, per axis; taken by the enclosing ScrollArea. Rust: `pass_state::ScrollTarget`. *>
struct ScrollTarget
{
	Vec2b has;          // is there a target on this axis
	Rangef[2] range;    // the screen range to bring into view
	Vec2b has_align;    // is `align` set (else: scroll just enough)
	Align[2] align;     // where in the view to put the range
	Vec2b has_animation;  // is `animation` set (else: the ScrollArea's default, see `ScrollArea.animated`)
	ScrollAnimation[2] animation;  // how to animate the scrolling (Rust: `ScrollTarget::animation`)
}

<* Memory key of the pending `ScrollTarget`. *>
const Id SCROLL_TARGET_ID @private = (Id)0x5C2011_7A26E7 | 1;
<* Memory key of the number of ScrollAreas whose contents are being added (for `has_scrolling_ancestor`). *>
const Id SCROLL_DEPTH_ID @private = (Id)0x5C2011_DE9781 | 1;

<*
 Scroll the enclosing ScrollArea so that `rect` (screen coordinates) becomes visible.
 With `align` the rect is put at the top/center/bottom of the view; without, it scrolls just enough.
 Rust: `Ui::scroll_to_rect(rect, align)`.
*>
fn void Ui.scroll_to_rect(&self, Rect rect, Align* align = null) => set_scroll_target(self.ctx, rect, align);

fn void set_scroll_target(Context* ctx, Rect rect, Align* align, ScrollAnimation* animation = null) @private
{
	ScrollTarget* t = ctx.memory().data.get_or_default(SCROLL_TARGET_ID, ScrollTarget);
	for (int d = 0; d < 2; d++)
	{
		t.has[d] = true;
		t.range[d] = rect.range_along(d);
		t.has_align[d] = align != null;
		if (align) t.align[d] = *align;
		t.has_animation[d] = animation != null;
		if (animation) t.animation[d] = *animation;
	}
}

<* Scroll the enclosing ScrollArea so this widget becomes visible. Rust: `Response::scroll_to_me`. *>
fn void Response.scroll_to_me(&self, Align* align = null) => set_scroll_target(self.ctx, self.rect, align);

// ---------------------------------------------------------------------------------------------------------------------
// Builder

<*
 The maximum width of the outer frame of the scroll area. Use `float::inf` if you want the scroll area to
 expand to fit the surrounding `Ui` (default). See also `ScrollArea.auto_shrink`. Rust: `ScrollArea::max_width`.
*>
fn ScrollArea ScrollArea.max_width(self, float w) { self.max_size_.x = w; return self; }
<*
 The maximum height of the outer frame of the scroll area. Use `float::inf` if you want the scroll area to
 expand to fit the surrounding `Ui` (default). See also `ScrollArea.auto_shrink`. Rust: `ScrollArea::max_height`.
*>
fn ScrollArea ScrollArea.max_height(self, float h) { self.max_size_.y = h; return self; }
<*
 The minimum width of a horizontal scroll area which requires scroll bars. The `ScrollArea` will only become
 smaller than this if the content is smaller than this (and so we don't require scroll bars). Default: `64.0`.
 Rust: `ScrollArea::min_scrolled_width`.
*>
fn ScrollArea ScrollArea.min_scrolled_width(self, float w) { self.min_scrolled_size_.x = w; return self; }
<*
 The minimum height of a vertical scroll area which requires scroll bars. The `ScrollArea` will only become
 smaller than this if the content is smaller than this (and so we don't require scroll bars). Default: `64.0`.
 Rust: `ScrollArea::min_scrolled_height`.
*>
fn ScrollArea ScrollArea.min_scrolled_height(self, float h) { self.min_scrolled_size_.y = h; return self; }
<*
 Set the visibility of both horizontal and vertical scroll bars. With `VISIBLE_WHEN_NEEDED` (default), the
 scroll bar will be visible only when needed. Rust: `ScrollArea::scroll_bar_visibility`.
*>
fn ScrollArea ScrollArea.scroll_bar_visibility(self, ScrollBarVisibility v) { self.scroll_bar_visibility_ = v; return self; }
<*
 Specify within which screen-space rectangle to show the scroll bars (default: the visible part of the area).
 This can be used to move the scroll bars to a smaller region of the `ScrollArea`, for instance if you are
 painting a sticky header on top of it. Rust: `ScrollArea::scroll_bar_rect`.
*>
fn ScrollArea ScrollArea.scroll_bar_rect(self, Rect r) { self.has_scroll_bar_rect = true; self.scroll_bar_rect_ = r; return self; }
<* A source for the unique `Id`, e.g. `.id_salt("second_scroll_area")`; needed to tell two scroll areas apart in the same Ui. Rust: `ScrollArea::id_salt`. *>
fn ScrollArea ScrollArea.id_salt(self, String salt) { self.has_id_salt = true; self.id_salt_ = salt; return self; }
<*
 Set the horizontal and vertical scroll offset position this frame. Positive offset means scrolling
 down/right. See also `vertical_scroll_offset`, `horizontal_scroll_offset`, `Ui.scroll_to_cursor` and
 `Response.scroll_to_me`. Rust: `ScrollArea::scroll_offset`.
*>
fn ScrollArea ScrollArea.scroll_offset(self, Vec2 o) { self.has_offset = vec2b::TRUE; self.offset_ = o; return self; }
<*
 Set the vertical scroll offset position this frame. Positive offset means scrolling down.
 See also `scroll_offset`, `Ui.scroll_to_cursor` and `Response.scroll_to_me`. Rust: `ScrollArea::vertical_scroll_offset`.
*>
fn ScrollArea ScrollArea.vertical_scroll_offset(self, float y) { self.has_offset.y = true; self.offset_.y = y; return self; }
<*
 Set the horizontal scroll offset position this frame. Positive offset means scrolling right.
 See also `scroll_offset`, `Ui.scroll_to_cursor` and `Response.scroll_to_me`. Rust: `ScrollArea::horizontal_scroll_offset`.
*>
fn ScrollArea ScrollArea.horizontal_scroll_offset(self, float x) { self.has_offset.x = true; self.offset_.x = x; return self; }
<*
 Set the cursor used when the mouse pointer is hovering over contents that can be drag-scrolled. Only applies
 if drag-scrolling is enabled by `scroll_source`. Any changes to the mouse cursor made within the contents of
 the `ScrollArea` will override this setting. Rust: `ScrollArea::on_hover_cursor`.
*>
fn ScrollArea ScrollArea.on_hover_cursor(self, CursorIcon c) { self.has_on_hover_cursor = true; self.on_hover_cursor_ = c; return self; }
<*
 Set the cursor used when the `ScrollArea` is being dragged. Only applies if drag-scrolling is enabled by
 `scroll_source`. Any changes to the mouse cursor made within the contents of the `ScrollArea` will override
 this setting. Rust: `ScrollArea::on_drag_cursor`.
*>
fn ScrollArea ScrollArea.on_drag_cursor(self, CursorIcon c) { self.has_on_drag_cursor = true; self.on_drag_cursor_ = c; return self; }
<* Turn on/off scrolling on the horizontal axis. Rust: `ScrollArea::hscroll`. *>
fn ScrollArea ScrollArea.hscroll(self, bool h) { self.scroll_.x = h; return self; }
<* Turn on/off scrolling on the vertical axis. Rust: `ScrollArea::vscroll`. *>
fn ScrollArea ScrollArea.vscroll(self, bool v) { self.scroll_.y = v; return self; }
<* Turn on/off scrolling on the horizontal/vertical axes (x, y). Rust: `ScrollArea::scroll`. *>
fn ScrollArea ScrollArea.scroll(self, Vec2b direction_enabled) { self.scroll_ = direction_enabled; return self; }
<*
 Control the scrolling behavior: what sources the `ScrollArea` uses for scrolling the contents (bars,
 dragging, wheel). This can be used, for example, to optionally freeze scrolling while the user is typing
 text in a `TextEdit` widget contained within the scroll area. Rust: `ScrollArea::scroll_source`.
*>
fn ScrollArea ScrollArea.scroll_source(self, ScrollSource s) { self.scroll_source_ = s; return self; }
<*
 The scroll amount caused by a mouse wheel scroll is multiplied by this amount. Independent for each scroll
 direction. Defaults to `{ 1.0, 1.0 }`. This can invert or effectively disable mouse scrolling.
 Rust: `ScrollArea::wheel_scroll_multiplier`.
*>
fn ScrollArea ScrollArea.wheel_scroll_multiplier(self, Vec2 m) { self.wheel_scroll_multiplier_ = m; return self; }
<*
 For each axis, should the containing area shrink if the content is small? If `true`, egui will add blank
 space outside the scroll area. If `false`, egui will add blank space inside the scroll area. Default: `true`.
 Rust: `ScrollArea::auto_shrink([x, y])`.
*>
fn ScrollArea ScrollArea.auto_shrink(self, bool x, bool y) { self.auto_shrink_ = { x, y }; return self; }
<* Should the scroll area animate `scroll_to_*` functions? Default: `true`. Rust: `ScrollArea::animated`. *>
fn ScrollArea ScrollArea.animated(self, bool a) { self.animated_ = a; return self; }
<*
 Extra margin added around the contents, inside the scrolled region. The scroll bars will be either on top
 of this margin, or outside of it, depending on the value of `ScrollStyle.floating`.
 Default: `Spacing.scroll.content_margin`. Rust: `ScrollArea::content_margin`.
*>
fn ScrollArea ScrollArea.content_margin(self, Margin m) { self.has_content_margin = true; self.content_margin_ = m; return self; }
<*
 The scroll handle will stick to the rightmost position even while the content size changes dynamically.
 This can be useful to simulate text scrollers coming in from the right hand side. The scroll handle remains
 stuck until the user manually changes position. Once "unstuck" it will remain focused on whatever content
 viewport the user left it on. If the scroll handle is dragged all the way to the right it will again become
 stuck and remain there until manually pulled from the end position. Rust: `ScrollArea::stick_to_right`.
*>
fn ScrollArea ScrollArea.stick_to_right(self, bool s) { self.stick_to_end_.x = s; return self; }
<*
 The scroll handle will stick to the bottom position even while the content size changes dynamically. This
 can be useful to simulate terminal UIs or log/info scrollers. The scroll handle remains stuck until the user
 manually changes position. Once "unstuck" it will remain focused on whatever content viewport the user left
 it on. If the scroll handle is dragged to the bottom it will again become stuck and remain there until
 manually pulled from the end position. Rust: `ScrollArea::stick_to_bottom`.
*>
fn ScrollArea ScrollArea.stick_to_bottom(self, bool s) { self.stick_to_end_.y = s; return self; }
<* Is scrolling enabled on any axis? Rust: `ScrollArea::is_any_scroll_enabled` (pub(crate)). *>
fn bool ScrollArea.is_any_scroll_enabled(&self) => self.scroll_.x || self.scroll_.y;

// ---------------------------------------------------------------------------------------------------------------------
// State

<* A `scroll_to_*` animation of one axis. Rust: `ScrollingToTarget`. *>
struct ScrollingToTarget
{
	double[2] animation_time_span;  // start and end time
	float start_offset;  // offset when the animation started
	float target_offset;  // where it ends
}

<*
 Remembered between frames: the scroll offset, velocity and bar state. This is Rust's `scroll_area::State`
 (named ScrollState here, as `State` is too generic for module egui). Constructors: `egui::scroll_state`.
*>
struct ScrollState
{
	bool initialized;  // have the defaults been applied (Rust: `Default for State`)
	<*
	 Positive offset means scrolling down/right. This can be outside of the valid range while the user is
	 rubber-banding past the edge of the content (see `KineticScrollStyle.rubber_band`). See
	 `ScrollState.clamped_offset` and `ScrollState.unclamped_offset`.
	*>
	Vec2 offset;
	<*
	 The largest valid offset (not an overscroll), as of last frame: `content_size - viewport_size`.
	 Can be negative if the content is smaller than the viewport.
	*>
	Vec2 max_offset;
	Vec2b animating;  // moving towards `offset_target` (Rust: `offset_target[d].is_some()`)
	<* Where to quickly but smoothly scroll to (per axis, while `animating`). *>
	ScrollingToTarget[2] offset_target;
	<* Were the scroll bars visible last frame? (Rust: `show_scroll`) *>
	Vec2b show_bar;
	<* The content was too large to fit the frame, per axis. *>
	Vec2b content_is_too_large;
	<* Did the user interact (hover or drag) the scroll bars last frame? *>
	Vec2b scroll_bar_interaction;
	<*
	 Velocity of the offset (points per second), used for kinetic scrolling and rubber-banding.
	 Positive means the offset is increasing, i.e. the content is scrolling down/right.
	*>
	Vec2 vel;
	<*
	 Is the scroll sticky (for `stick_to_*`). This is true while the scroll handle is in the end position and
	 remains that way until the user moves the scroll handle. Once unstuck (false) it remains false until the
	 scroll touches the end position, which reenables stickiness.
	*>
	Vec2b scroll_stuck_to_end;
	bool has_interact_rect;  // is `interact_rect` set
	<* Area that can be dragged. This is the size of the content from the last frame (the inner rect). *>
	Rect interact_rect;
	<*
	 Did we already bounce off the edge during the current momentum scroll? On macOS, after a quick trackpad
	 swipe the OS keeps sending scroll events long after the fingers have left the trackpad, with decaying
	 speed. That is how kinetic scrolling works there. When those reach the edge we bounce once, and then
	 ignore the rest of them, so they don't keep pushing the content out.
	*>
	Vec2b bounced_this_momentum;
	Vec2 content_size;  // size of the contents last frame
	Vec2 inner_size;  // size of the visible part last frame
}

<* Store the state, e.g. after changing its offset. Rust: `State::store`. *>
fn void ScrollState.store(self, Context* ctx, Id id) => ctx.memory().data.insert_persisted(id, self);
<*
 The current kinetic scrolling velocity of the offset, in ui points per second. Positive means the offset is
 increasing, i.e. the content is scrolling down/right. Rust: `State::velocity`.
*>
fn Vec2 ScrollState.velocity(&self) => self.vel;
<*
 The scroll offset, clamped to the valid range `0..=max_offset`. Positive means scrolled down/right.
 This differs from `ScrollState.unclamped_offset` only while the user is rubber-banding past the edge of the
 content. Rust: `State::clamped_offset`.
*>
fn Vec2 ScrollState.clamped_offset(&self)
	=> { scroll_bounds(self.max_offset.x).clamp(self.offset.x), scroll_bounds(self.max_offset.y).clamp(self.offset.y) };
<*
 The scroll offset, which can be outside of the valid range while the user is rubber-banding past the edge of
 the content (see `KineticScrollStyle.rubber_band`). Positive means scrolled down/right. This is where the
 content is actually drawn. Rust: `State::unclamped_offset`.
*>
fn Vec2 ScrollState.unclamped_offset(&self) => self.offset;
<*
 How far past the edge of the content we are, in ui points. Negative means past the start (top/left),
 positive means past the end (bottom/right). Zero when not rubber-banding. Rust: `State::overscroll`.
*>
fn Vec2 ScrollState.overscroll(&self) => self.offset - self.clamped_offset();
<* Deprecated in Rust: use `clamped_offset` or `unclamped_offset`. Rust: `State::offset`. *>
fn Vec2 ScrollState.get_offset(&self) => self.clamped_offset();

fn void ScrollState.init_defaults(&self)
{
	if (self.initialized) return;
	self.initialized = true;
	self.scroll_stuck_to_end = vec2b::TRUE;
}

<* What `ScrollArea.show` returns. Rust: `ScrollAreaOutput`. *>
struct ScrollAreaOutput
{
	<* What the user closure returned: here its `user` pointer, where it put its result (see `InnerResponse`). *>
	void* inner;
	<* `Id` of the `ScrollArea` (of its state in Memory). *>
	Id id;
	Response response;  // the area's response
	Vec2 offset;  // current scroll offset (Rust: `state.offset`)
	<* The size of the content. If this is larger than `inner_rect`, then there was need for scrolling. *>
	Vec2 content_size;
	<* Where on the screen the content is (excludes scroll bars). *>
	Rect inner_rect;
	<* The current state of the scroll area (after this frame). *>
	ScrollState state;
}

// ---------------------------------------------------------------------------------------------------------------------
// Showing

<*
 Show the `ScrollArea`, and add the contents to the viewport. If the inner area can be very long, consider
 using `ScrollArea.show_rows` instead. Rust: `ScrollArea::show`.
*>
fn ScrollAreaOutput ScrollArea.show(&self, Ui* ui, UiFn add_contents, void* user = null)
{
	ShowCall call = { add_contents, user };
	return self.show_viewport_dyn(ui, fn (Ui* ui, Rect viewport, void* data) {
		ShowCall* c = data;
		c.add_contents(ui, c.user);
	}, &call, user);
}

struct ShowCall @private
{
	UiFn add_contents;
	void* user;
}

<*
 Efficiently show only the visible part of a large number of rows: a list of `total_rows` rows of equal height. `add_contents` gets
 the range of rows to add. `inner` of the result is `user`. Rust: `ScrollArea::show_rows`.
*>
fn ScrollAreaOutput ScrollArea.show_rows(&self, Ui* ui, float row_height_sans_spacing, usz total_rows, ScrollRowsFn add_contents, void* user = null)
{
	RowsCall call = { add_contents, user, row_height_sans_spacing, total_rows };
	return self.show_viewport_dyn(ui, fn (Ui* ui, Rect viewport, void* data) {
		RowsCall* c = data;
		float spacing = ui.style.spacing.item_spacing.y;
		float row_height_with_spacing = c.row_height + spacing;
		ui.set_height(math::max(row_height_with_spacing * (float)c.total_rows - spacing, 0.0f));
		usz min_row = (usz)math::max(math::floor(viewport.min.y / row_height_with_spacing), 0.0f);
		usz max_row = (usz)math::max(math::ceil(viewport.max.y / row_height_with_spacing), 0.0f) + 1;
		if (max_row > c.total_rows)
		{
			usz diff = max_row > min_row ? max_row - min_row : 0;
			max_row = c.total_rows;
			min_row = c.total_rows > diff ? c.total_rows - diff : 0;
		}
		Rect max_rect = ui.max_rect();
		float y_min = max_rect.min.y + (float)min_row * row_height_with_spacing;
		float y_max = max_rect.min.y + (float)max_row * row_height_with_spacing;
		Rect rect = rect::from_min_max({ max_rect.min.x, y_min }, { max_rect.max.x, y_max });
		Ui viewport_ui = ui.new_child_at(rect, ui.placer.layout, "rows");
		viewport_ui.skip_ahead_auto_ids(min_row);   // consistent ids
		c.add_contents(&viewport_ui, min_row, max_row, c.user);
		ui.close_menu_requested |= viewport_ui.close_menu_requested;
		ui.advance_cursor_after_rect(viewport_ui.min_rect());
	}, &call, user);
}

struct RowsCall @private
{
	ScrollRowsFn add_contents;
	void* user;
	float row_height;
	usz total_rows;
}

<*
 This can be used to only paint the visible part of the contents: like `show`, but `add_contents` also gets
 the viewport rectangle, which is the relative view of the content (in content coordinates). So if the passed
 rect has min = zero, then show the top left content (the user has not scrolled). `inner` of the result is `user`. Rust: `ScrollArea::show_viewport`.
*>
fn ScrollAreaOutput ScrollArea.show_viewport(&self, Ui* ui, ScrollViewportFn add_contents, void* user = null)
	=> self.show_viewport_dyn(ui, add_contents, user, user);

<* Is `ui` inside (the contents of) another `ScrollArea`? Rust: `has_scrolling_ancestor`. *>
fn bool has_scrolling_ancestor(Ui* ui) @private
{
	int* depth = ui.ctx.memory().data.get(SCROLL_DEPTH_ID, int);
	return depth && *depth > 0;
}

<* The interaction behind `show`, `show_rows` and `show_viewport`. Rust: `ScrollArea::begin` + `Prepared::end`. *>
fn ScrollAreaOutput ScrollArea.show_viewport_dyn(&self, Ui* ui, ScrollViewportFn add_contents, void* user, void* inner_ptr)
{
	Context* ctx = ui.ctx;
	ScrollStyle* ss = &ui.style.spacing.scroll;
	Id id = self.has_id_salt ? ui.id.with(self.id_salt_) : ui.auto_id_with("__scroll_area");
	ScrollState* st = ctx.memory().data.get_or_default(id, ScrollState);
	st.init_defaults();
	for (int d = 0; d < 2; d++)
	{
		if (self.has_offset[d])
		{
			st.offset[d] = self.offset_[d];
			st.animating[d] = false;
		}
	}
	double now = ctx.input().time;
	float dt = math::min(ctx.input().stable_dt, 0.1f);
	Vec2b direction_enabled = self.scroll_;
	bool scrolling_ancestor = has_scrolling_ancestor(ui);

	float bar_space = ss.floating ? 0.0f : ss.allocated_width();
	Rect avail = ui.available_rect_before_wrap();
	Vec2 outer_size = { math::min(avail.width(), self.max_size_.x), math::min(avail.height(), self.max_size_.y) };
	// Without a known height (e.g. in a window) use the max size, or a reasonable default.
	if (!math::is_finite(outer_size.y)) outer_size.y = math::min(self.max_size_.y, 300.0f);
	if (!math::is_finite(outer_size.x)) outer_size.x = math::min(self.max_size_.x, 300.0f);

	Vec2b show_bar = direction_enabled & st.show_bar;
	switch (self.scroll_bar_visibility_)
	{
		case ALWAYS_HIDDEN: show_bar = vec2b::FALSE;
		case ALWAYS_VISIBLE: show_bar = direction_enabled;
		default: break;
	}
	Vec2 full_outer_size = outer_size;  // before the auto-shrink below
	for (int d = 0; d < 2; d++)
	{
		if (direction_enabled[d]) outer_size[d] = math::max(outer_size[d], self.min_scrolled_size_[d]);
		full_outer_size[d] = outer_size[d];
		// Only on a scrolling axis: on the others the contents get the inner size as their max size, so shrinking to
		// last frame's contents would keep contents that fill `available_size()` from ever growing (Rust shrinks
		// non-scrolling axes only at the end, see `final_inner_size`).
		if (direction_enabled[d] && self.auto_shrink_[d] && st.content_size[d] > 0)
		{
			float other_bar = show_bar[1 - d] ? bar_space : 0.0f;
			outer_size[d] = math::min(outer_size[d], st.content_size[d] + other_bar);
		}
	}
	Rect outer = rect::from_min_size(avail.min, outer_size);
	Rect inner = outer;
	if (show_bar[1]) inner.max.x -= bar_space;
	if (show_bar[0]) inner.max.y -= bar_space;

	// Physics of each axis, with last frame's bounds.
	KineticScrollStyle kinetic = ss.kinetic;
	AxisPhysics[2] physics;
	for (int d = 0; d < 2; d++)
	{
		physics[d] = { scroll_bounds(st.max_offset[d]), inner.size()[d], kinetic };
		physics[d].style.rubber_band = kinetic.rubber_band && direction_enabled[d] && st.content_is_too_large[d];
	}
	Vec2b rubber_banding = vec2b::FALSE;

	// Register the area before the contents so that the contents get the hover.
	Response response = ui.interact(outer, id, SENSE_HOVER);

	// Drag the contents to scroll (registered before the contents, so they take precedence).
	bool has_drag = false;
	Response drag_response;
	if (self.scroll_source_.drag.enabled(ctx) && ui.is_enabled() && st.content_is_too_large.any_())
	{
		Rect drag_rect = st.has_interact_rect ? st.interact_rect : inner;
		drag_response = ui.interact(drag_rect, id.with("area"), SENSE_DRAG);
		has_drag = true;
		if (drag_response.dragged() && self.has_on_drag_cursor)
		{
			ctx.set_cursor_icon(self.on_drag_cursor_);
		}
		else if (drag_response.hovered() && self.has_on_hover_cursor)
		{
			ctx.set_cursor_icon(self.on_hover_cursor_);
		}
	}
	if (has_drag && drag_response.dragged())
	{
		Vec2 pointer_delta = ctx.input().pointer.delta;
		for (int d = 0; d < 2; d++)
		{
			if (!direction_enabled[d]) continue;
			st.offset[d] = physics[d].drag(st.offset[d], -pointer_delta[d]);
			rubber_banding[d] = physics[d].is_rubber_banding(st.offset[d]);
			st.scroll_stuck_to_end[d] = false;
			st.animating[d] = false;
		}
	}
	else
	{
		if (has_drag && drag_response.drag_stopped())
		{
			st.vel = -(direction_enabled.to_vec2() * ctx.input().pointer.velocity);
		}
		MouseWheelSource? source = ctx.input().scroll_source();
		bool fingers_on_trackpad = @ok(source) && source!! == TRACKPAD;
		bool hold_overscroll = fingers_on_trackpad && response.contains_pointer();
		for (int d = 0; d < 2; d++)
		{
			if (physics[d].step(&st.offset[d], &st.vel[d], dt, hold_overscroll)) ctx.request_repaint();
			rubber_banding[d] = physics[d].is_rubber_banding(st.offset[d]);
		}
	}

	// `scroll_to_*` animations.
	for (int d = 0; d < 2; d++)
	{
		if (!st.animating[d]) continue;
		st.vel[d] = 0.0f;
		ScrollingToTarget* tgt = &st.offset_target[d];
		double span = tgt.animation_time_span[1] - tgt.animation_time_span[0];
		float t = span > 0 ? (float)((now - tgt.animation_time_span[0]) / span) : 1.0f;
		if (t >= 1.0f || math::abs(st.offset[d] - tgt.target_offset) < 1.0f && t > 0.0f)
		{
			st.offset[d] = tgt.target_offset;
			st.animating[d] = false;
		}
		else
		{
			st.offset[d] = emath::lerp(tgt.start_offset, tgt.target_offset, emath::ease_in_ease_out(math::max(t, 0.0f)));
			ctx.request_repaint();
		}
	}

	// A scroll target set before this area is not for us: keep it for the enclosing area.
	ScrollTarget saved_target;
	ScrollTarget* pending = ctx.memory().data.get(SCROLL_TARGET_ID, ScrollTarget);
	if (pending)
	{
		saved_target = *pending;
		*pending = {};
	}

	// Tell the contents to *try* to fit in the visible area (unshrunk), as Rust does: they may grow past it on the
	// scrolling axes. An infinite max rect would put e.g. vertically centered layouts at y = inf.
	Vec2 full_inner_size = full_outer_size - (outer.size() - inner.size());  // minus the scroll bars
	Vec2 content_max = { direction_enabled[0] ? full_inner_size.x : inner.width(), direction_enabled[1] ? full_inner_size.y : inner.height() };
	Rect content_max_rect = rect::from_min_size(inner.min - st.offset, content_max);
	Ui content = child_ui_with_info(ui, content_max_rect, ui.placer.layout, "scroll", ui_stack_info::new(SCROLL_AREA));
	content.id = id.with("contents");
	content.next_auto_id_salt = (ulong)content.id.with("auto");
	content.painter.clip_rect = inner.intersect(ui.painter.clip_rect);
	Rect viewport = rect::from_min_size(st.offset, inner.size());
	Margin margin = self.has_content_margin ? self.content_margin_ : ss.content_margin;
	int* depth = ctx.memory().data.get_or_default(SCROLL_DEPTH_ID, int);
	(*depth)++;
	if (margin.sum() == vec2::ZERO)
	{
		add_contents(&content, viewport, user);
	}
	else
	{
		FramePrepared fp = frame::new().inner_margin(margin).begin(&content);
		add_contents(&fp.content_ui, viewport, user);
		fp.end(&content);
	}
	depth = ctx.memory().data.get_or_default(SCROLL_DEPTH_ID, int);
	(*depth)--;
	ui.close_menu_requested |= content.close_menu_requested;
	st = ctx.memory().data.get_or_default(id, ScrollState);   // the contents may have added map entries

	Vec2 content_size = content.min_rect().max - content_max_rect.min;
	Vec2 inner_size = inner.size();
	Vec2 max_offset = math::max(content_size - inner_size, vec2::ZERO);
	Vec2 old_offset = st.offset;
	Vec2b had_explicit_scroll_adjustment = vec2b::FALSE;

	// Scroll targets set by the contents (`Ui.scroll_to_rect`, `Response.scroll_to_me`).
	ScrollTarget* target = ctx.memory().data.get(SCROLL_TARGET_ID, ScrollTarget);
	for (int d = 0; d < 2; d++)
	{
		if (!target || !target.has[d]) continue;
		target.has[d] = false;  // taken on both axes, so it doesn't leak to other areas
		if (!direction_enabled[d]) continue;
		Rangef range = target.range[d];
		float min = content_max_rect.min[d];
		float clip_start = content.painter.clip_rect.min[d];
		float clip_end = content.painter.clip_rect.max[d];
		float clip_size = clip_end - clip_start;
		float spacing = content.style.spacing.item_spacing[d];
		float delta = 0.0f;
		if (!math::is_finite(range.min) || !math::is_finite(range.max))
		{
			delta = max_offset[d] - st.offset[d];  // e.g. "scroll to the end"
		}
		else if (target.has_align[d])
		{
			float f = target.align[d].to_factor();
			float offset = emath::lerp(range.min, range.max, f) - (min + clip_size * f);
			spacing *= f * 2.0f - 1.0f;
			delta = offset + spacing - st.offset[d];
		}
		else if (range.min < clip_start && range.max < clip_end)
		{
			delta = -math::min(clip_start - range.min + spacing, clip_end - range.max - spacing);
		}
		else if (range.max > clip_end && range.min > clip_start)
		{
			delta = math::min(range.max - clip_end + spacing, range.min - clip_start - spacing);
		}
		if (delta == 0.0f) continue;
		had_explicit_scroll_adjustment[d] = true;
		float target_offset = math::clamp(st.offset[d] + delta, 0.0f, max_offset[d]);
		ScrollAnimation animation = target.has_animation[d] ? target.animation[d] : ui.style.scroll_animation;
		if (!self.animated_ || animation.duration.max <= 0.0f)
		{
			st.offset[d] = target_offset;
			st.animating[d] = false;
		}
		else if (st.animating[d])
		{
			st.offset_target[d].target_offset = target_offset;
		}
		else
		{
			float duration = math::clamp(math::abs(target_offset - st.offset[d]) / animation.points_per_second, animation.duration.min, animation.duration.max);
			st.animating[d] = true;
			st.offset_target[d] = { { now, now + duration }, st.offset[d], target_offset };
		}
		ctx.request_repaint();
	}
	if (pending || target)
	{
		ScrollTarget* t = ctx.memory().data.get_or_default(SCROLL_TARGET_ID, ScrollTarget);
		for (int d = 0; d < 2; d++)
		{
			if (saved_target.has[d] && !t.has[d])
			{
				t.has[d] = true;
				t.range[d] = saved_target.range[d];
				t.has_align[d] = saved_target.has_align[d];
				t.align[d] = saved_target.align[d];
				t.has_animation[d] = saved_target.has_animation[d];
				t.animation[d] = saved_target.animation[d];
			}
		}
	}

	// Mouse wheel.
	bool dragging_background = has_drag && drag_response.dragged();
	if (self.scroll_source_.mouse_wheel && ui.is_enabled()
	    && ((response.contains_pointer() && !ctx.is_using_pointer()) || dragging_background))
	{
		bool always_scroll_enabled_direction = ui.style.always_scroll_the_only_direction && direction_enabled[0] != direction_enabled[1];
		MouseWheelSource? source = ctx.input().scroll_source();
		for (int d = 0; d < 2; d++)
		{
			if (!direction_enabled[d]) continue;
			Vec2 smooth = ctx.input().smooth_scroll_delta;
			float scroll_delta = always_scroll_enabled_direction ? smooth.x + smooth.y : smooth[d];
			scroll_delta *= self.wheel_scroll_multiplier_[d];
			AxisPhysics p = physics[d];
			p.bounds = scroll_bounds(max_offset[d]);   // this frame's bounds are known now
			WheelScroll wheel = { .delta = -scroll_delta, .can_chain_to_parent = scrolling_ancestor, .dt = dt };
			if (try s = source)
			{
				wheel.has_source = true;
				wheel.source = s;
			}
			if (p.wheel(&st.offset[d], &st.vel[d], wheel, &st.bounced_this_momentum[d]))
			{
				rubber_banding[d] = p.is_rubber_banding(st.offset[d]);
				if (always_scroll_enabled_direction)
				{
					ctx.input().smooth_scroll_delta = vec2::ZERO;
				}
				else
				{
					ctx.input().smooth_scroll_delta[d] = 0.0f;   // consumed: outer scroll areas don't scroll too
				}
				st.scroll_stuck_to_end[d] = false;
				st.animating[d] = false;
			}
		}
	}

	// Stick to the end when new contents arrive.
	for (int d = 0; d < 2; d++)
	{
		if (self.stick_to_end_[d] && st.scroll_stuck_to_end[d] && !had_explicit_scroll_adjustment[d])
		{
			st.offset[d] = max_offset[d];
		}
	}

	// Scroll bars.
	Rect bar_inner = self.has_scroll_bar_rect ? self.scroll_bar_rect_ : inner;
	Rect bar_outer = self.has_scroll_bar_rect ? self.scroll_bar_rect_ : outer;
	for (int d = 0; d < 2; d++)
	{
		if (!show_bar[d])
		{
			st.scroll_bar_interaction[d] = false;
			continue;
		}
		// The full-width bar area (it is also where a floating bar can be grabbed).
		Rect bar;
		float bw = ss.bar_width;
		if (d == 1)
		{
			float right = ss.floating ? bar_inner.max.x - ss.bar_outer_margin : bar_outer.max.x - ss.bar_outer_margin;
			bar = rect::from_min_max({ right - bw, bar_inner.min.y }, { right, bar_inner.max.y });
		}
		else
		{
			float bottom = ss.floating ? bar_inner.max.y - ss.bar_outer_margin : bar_outer.max.y - ss.bar_outer_margin;
			bar = rect::from_min_max({ bar_inner.min.x, bottom - bw }, { bar_inner.max.x, bottom });
		}
		float track_len = d == 1 ? bar.height() : bar.width();
		float visible_frac = content_size[d] > 0 ? math::min(inner_size[d] / content_size[d], 1.0f) : 1.0f;
		float handle_len = math::min(math::max(track_len * visible_frac, ss.handle_min_length), track_len);
		float travel = track_len - handle_len;
		float t = max_offset[d] > 0 ? math::clamp(st.offset[d] / max_offset[d], 0.0f, 1.0f) : 0.0f;
		float handle_start = (d == 1 ? bar.min.y : bar.min.x) + t * travel;

		Response br = ui.interact(bar, id.with(d == 1 ? "__vbar" : "__hbar"), self.scroll_source_.scroll_bar ? SENSE_CLICK_AND_DRAG : SENSE_HOVER);
		if (br.dragged() && travel > 0)
		{
			st.offset[d] = math::clamp(st.offset[d], 0.0f, max_offset[d]) + ctx.input().pointer.delta[d] * max_offset[d] / travel;
			st.scroll_stuck_to_end[d] = false;
			st.vel[d] = 0.0f;
		}
		else if (try p = ctx.input().pointer.latest_pos() && br.is_pointer_button_down_on() && ctx.input().pointer.primary_pressed())
		{
			float along = d == 1 ? p.y : p.x;
			if ((along < handle_start || along > handle_start + handle_len) && travel > 0)
			{
				// Click on the track: center the handle there.
				float pos = along - (d == 1 ? bar.min.y : bar.min.x) - handle_len * 0.5f;
				st.offset[d] = math::clamp(pos / travel, 0.0f, 1.0f) * max_offset[d];
				st.scroll_stuck_to_end[d] = false;
				st.vel[d] = 0.0f;
			}
		}
		st.scroll_bar_interaction[d] = br.hovered() || br.dragged();

		// egui's floating bars: thin and faint until the pointer is close, then full width.
		bool interacting = br.hovered() || br.dragged();
		float bg_opacity = ss.dormant_background_opacity;
		float handle_opacity = ss.dormant_handle_opacity;
		if (interacting)
		{
			bg_opacity = ss.interact_background_opacity;
			handle_opacity = ss.interact_handle_opacity;
		}
		else if (response.contains_pointer())
		{
			bg_opacity = ss.active_background_opacity;
			handle_opacity = ss.active_handle_opacity;
		}
		float width = bw;
		if (ss.floating)
		{
			float wide = ctx.animate_bool(id.with(d == 1 ? "__vbar_w" : "__hbar_w"), interacting);
			width = ss.floating_width + (bw - ss.floating_width) * wide;
			float fade = ctx.animate_bool(id.with(d == 1 ? "__vbar_a" : "__hbar_a"), interacting || response.contains_pointer());
			bg_opacity *= fade;
			handle_opacity = math::max(handle_opacity * fade, 0.0f);
		}
		Rect shown = d == 1 ? rect::from_min_max({ bar.max.x - width, bar.min.y }, bar.max)
		                    : rect::from_min_max({ bar.min.x, bar.max.y - width }, bar.max);
		Rect handle = d == 1 ? rect::from_min_size({ shown.min.x, handle_start }, { shown.width(), handle_len })
		                     : rect::from_min_size({ handle_start, shown.min.y }, { handle_len, shown.height() });
		Visuals* v = &ui.style.visuals;
		WidgetVisuals* wv = v.widgets.style(&br);
		CornerRadius radius = corner_radius::from(width * 0.5f);
		Color32 handle_color = ss.floating ? wv.fg_stroke.color : (interacting ? wv.fg_stroke.color : wv.bg_fill);
		Color32 track_color = v.extreme_bg_color;
		if (ui.ctx.has_style_sheet())
		{
			// Styling framework: `background` is the track, `accent-color` the handle, `border-radius` both.
			WidgetVisuals sb = { .bg_fill = track_color, .weak_bg_fill = track_color, .corner_radius = radius, .fg_stroke = { 1.0f, handle_color } };
			WidgetLook* look = ui.style_widget(SCROLL_BAR, &br, &sb);
			track_color = sb.bg_fill;
			radius = sb.corner_radius;
			if (look.props.has(ACCENT_COLOR)) handle_color = look.accent_color();
		}
		if (bg_opacity > 0) ui.painter.rect_filled(shown, radius, track_color.gamma_multiply(bg_opacity));
		if (handle_opacity > 0) ui.painter.rect_filled(handle, radius, handle_color.gamma_multiply(handle_opacity));
	}

	for (int d = 0; d < 2; d++)
	{
		if (!rubber_banding[d]) st.offset[d] = scroll_bounds(max_offset[d]).clamp(st.offset[d]);
	}
	if (st.offset != old_offset || content_size != st.content_size) ctx.request_repaint();
	Vec2 available_offset = content_size - inner_size;
	st.max_offset = available_offset;
	for (int d = 0; d < 2; d++)
	{
		bool suppress = had_explicit_scroll_adjustment[d] && st.animating[d];
		st.scroll_stuck_to_end[d] = !suppress
			&& (st.offset[d] >= available_offset[d] - 0.5f || (self.stick_to_end_[d] && available_offset[d] < 0.0f));
	}
	st.content_size = content_size;
	st.inner_size = inner_size;
	Vec2b too_large = { content_size.x > inner_size.x + 0.5f, content_size.y > inner_size.y + 0.5f };
	st.content_is_too_large = direction_enabled & too_large;
	st.show_bar = direction_enabled & too_large;
	// Account for the bar taking space: if a bar appears, the other axis loses room next frame.
	if (st.show_bar != show_bar) ctx.request_repaint();
	st.has_interact_rect = true;
	st.interact_rect = inner;

	// Rust `Prepared::end`: the size of the inner rect follows the contents on the axes that do not scroll (if
	// `auto_shrink`), shrinks to small contents on the axes that do, and never gets smaller than the contents when
	// not shrinking.
	Vec2 final_inner_size = inner_size;
	for (int d = 0; d < 2; d++)
	{
		switch
		{
			case direction_enabled[d] && self.auto_shrink_[d]: final_inner_size[d] = math::min(inner_size[d], content_size[d]);
			case direction_enabled[d]: break;
			case self.auto_shrink_[d]: final_inner_size[d] = content_size[d];
			default: final_inner_size[d] = math::max(inner_size[d], content_size[d]);
		}
	}
	Rect final_inner = rect::from_min_size(inner.min, final_inner_size);
	Rect final_outer = rect::from_min_size(inner.min, final_inner_size + (outer.size() - inner.size()));
	ui.placer.advance_after_rects(final_outer, final_outer, ui.style.spacing.item_spacing);
	ui.next_auto_id_salt++;
	return { inner_ptr, id, response, st.offset, content_size, final_inner, *st };
}

module egui::scroll_area;
import egui, emath::vec2b;

<*
 Create a scroll area where you decide which axis has scrolling enabled. For instance,
 `scroll_area::new(true, false)` enables horizontal scrolling. Rust: `ScrollArea::new([horizontal, vertical])`.
*>
fn ScrollArea new(bool horizontal, bool vertical)
	// `vec2b::new`, not a `{ horizontal, vertical }` literal: c3c 0.8.7 at -O1 and above drops the second element
	// of a bool-vector literal with run-time elements nested in an aggregate literal (`both()` scrolled only
	// horizontally in the optimised examples).
	=> { .scroll_ = vec2b::new(horizontal, vertical), .auto_shrink_ = vec2b::TRUE, .max_size_ = { float::inf, float::inf },
	     .min_scrolled_size_ = { 64.0f, 64.0f }, .scroll_source_ = { true, ON_TOUCH, true },
	     .wheel_scroll_multiplier_ = { 1.0f, 1.0f }, .animated_ = true };
<* Create a vertical scroll area. Rust: `ScrollArea::vertical`. *>
fn ScrollArea vertical() => new(false, true);
<* Create a horizontal scroll area. Rust: `ScrollArea::horizontal`. *>
fn ScrollArea horizontal() => new(true, false);
<* Create a bi-directional (horizontal and vertical) scroll area. Rust: `ScrollArea::both`. *>
fn ScrollArea both() => new(true, true);
<*
 Create a scroll area where both direction of scrolling is disabled. It's unclear why you would want to do
 this (turn it on later with `hscroll`/`vscroll`/`scroll`). Rust: `ScrollArea::neither`.
*>
fn ScrollArea neither() => new(false, false);

<* Constructors and associated items of `ScrollState` (Rust: `scroll_area::State`). *>
module egui::scroll_state;
import egui, emath::vec2b;

<* The state of a scroll area that was never shown. Rust: `State::default`. *>
fn ScrollState default_() => { .initialized = true, .scroll_stuck_to_end = vec2b::TRUE };
<*
 The state of the ScrollArea with this id (`ScrollAreaOutput.id`). Rust: `State::load`.
 @return? NOT_FOUND : "no such scroll area has been shown"
*>
fn ScrollState? load(Context* ctx, Id id)
{
	ScrollState* s = ctx.memory().data.get(id, ScrollState);
	if (!s) return NOT_FOUND~;
	return *s;
}

<* Associated constants of `ScrollSource`. *>
module egui::scroll_source;
import egui;

<* Nothing scrolls the area. Rust: `ScrollSource::NONE`. *>
const ScrollSource NONE = { false, NEVER, false };
<* Bars, dragging (even with a mouse) and the wheel. Rust: `ScrollSource::ALL`. *>
const ScrollSource ALL = { true, ALWAYS, true };
<* Only the scroll bars. Rust: `ScrollSource::SCROLL_BAR`. *>
const ScrollSource SCROLL_BAR = { true, NEVER, false };
<* Only dragging the contents. Rust: `ScrollSource::DRAG`. *>
const ScrollSource DRAG = { false, ALWAYS, false };
<* Only the mouse wheel. Rust: `ScrollSource::MOUSE_WHEEL`. *>
const ScrollSource MOUSE_WHEEL = { false, NEVER, true };
<* Rust's default: bars, wheel, and dragging on touch screens. Rust: `ScrollSource::default`. *>
fn ScrollSource default_() => { true, ON_TOUCH, true };

<* Associated items of `ScrollBarVisibility`. *>
module egui::scroll_bar_visibility;
import egui;

<* All values. Rust: `ScrollBarVisibility::ALL`. *>
const ScrollBarVisibility[3] ALL = { ALWAYS_HIDDEN, VISIBLE_WHEN_NEEDED, ALWAYS_VISIBLE };
