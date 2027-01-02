<*
 Response: the result of adding a widget to a Ui (egui/src/response.rs).
*>
module egui;
import emath, ecolor, epaint, std::io;

<*
 The result of adding a widget to a Ui: where it is and how the user interacts with it.

 A Response lets you know whether a widget is being hovered, clicked or dragged. It also lets you easily show a
 tooltip on hover.

 Whenever something gets added to a Ui, a Response object is returned. `Ui.add` returns a Response, as does
 `Ui.button`, and all similar shortcuts.
*>
struct Response
{
	<* The context. Used for optionally showing a tooltip and checking for more interactions. *>
	Context* ctx;
	<* Which layer the widget is part of. *>
	LayerId layer_id;
	<* The id of the widget/area this response pertains to. *>
	Id id;
	<* The area of the screen we are talking about. *>
	Rect rect;
	<*
	 The rectangle sensing interaction. This is sometimes smaller than `rect` because of clipping (e.g. when inside a
	 scroll area).
	*>
	Rect interact_rect;
	<*
	 The senses (click and/or drag) that the widget was interested in (if any).

	 Note: if `enabled` is `false`, then the widget effectively doesn't sense anything, but can still have the same
	 `Sense`. This is because the sense informs the styling of the widget, but we don't want to change the style when a
	 widget is disabled (that is handled by the `Painter` directly).
	*>
	Sense sense;
	<*
	 Was the widget enabled? If false, there was no interaction attempted and the widget should be drawn in a gray
	 disabled look.
	*>
	bool enabled;
	bool contains_pointer_; // see `contains_pointer()`
	bool hovered_; // see `hovered()`
	bool highlighted_; // see `highlighted()`
	bool[NUM_POINTER_BUTTONS] clicked_; // per button, see `clicked_by()`
	<*
	 Act as if clicked due to something else than a pointer click: the widget had keyboard focus and the user hit
	 Space or Enter. See `clicked()`. Rust: `Flags::FAKE_PRIMARY_CLICKED`.
	*>
	bool fake_primary_clicked_;
	bool double_clicked_; // see `double_clicked()`
	bool triple_clicked_; // see `triple_clicked()`
	bool drag_started_; // see `drag_started()`
	bool dragged_; // see `dragged()`
	bool drag_stopped_; // see `drag_stopped()`
	bool is_pointer_button_down_on_; // see `is_pointer_button_down_on()`
	bool has_interact_pos; // is `interact_pointer_pos_` set
	<*
	 Where the pointer (mouse/touch) was when this widget was clicked or dragged. Only valid if `has_interact_pos`;
	 see `interact_pointer_pos()`.
	*>
	Pos2 interact_pointer_pos_;
	bool changed_; // see `changed()`
	bool long_touched_; // see `long_touched()`
	bool invisible_; // the widget was added to an invisible Ui (see `visible()`)
	bool close_; // see `should_close()`
	bool has_intrinsic_size; // is `intrinsic_size_` set
	<*
	 The intrinsic / desired size of the widget. This is the size that a non-wrapped, non-truncated, non-justified
	 version of the widget would have. Only valid if `has_intrinsic_size` (else use `rect` instead).

	 At the time of writing, this is only used by external crates for improved layouting.
	*>
	Vec2 intrinsic_size_;
}

<*
 Returns true if this widget was clicked this frame by the primary button.

 A click is registered when the mouse or touch is released within a certain amount of time and distance from when
 and where it was pressed (without dragging).

 This will also return true if the widget was clicked via accessibility integration, or if the widget had keyboard
 focus and the user pressed Space/Enter.

 Note that the widget must be sensing clicks. Buttons sense clicks; labels do not (unless you give them a sense).
 You can use `Response.interact` to sense more things after adding a widget.
*>
fn bool Response.clicked(&self) => self.fake_primary_clicked_ || self.clicked_[PointerButton.PRIMARY.ordinal];
<*
 Returns true if this widget was clicked this frame by the secondary mouse button (e.g. the right mouse button).

 A click is registered when the mouse or touch is released within a certain amount of time and distance from when
 and where it was pressed.

 Note that the widget must be sensing clicks. Buttons sense clicks; labels do not (unless you give them a sense).

 This also returns true if the widget was pressed-and-held on a touch screen (see `long_touched`).
*>
fn bool Response.secondary_clicked(&self) => self.long_touched_ || self.clicked_[PointerButton.SECONDARY.ordinal];
<*
 Returns true if this widget was clicked this frame by the middle mouse button.

 A click is registered when the mouse or touch is released within a certain amount of time and distance from when
 and where it was pressed.

 Note that the widget must be sensing clicks. Buttons sense clicks; labels do not (unless you give them a sense).
*>
fn bool Response.middle_clicked(&self) => self.clicked_[PointerButton.MIDDLE.ordinal];
<* Returns true if this widget was double-clicked this frame by the primary button. *>
fn bool Response.double_clicked(&self) => self.double_clicked_;
<* Returns true if this widget was triple-clicked this frame by the primary button. *>
fn bool Response.triple_clicked(&self) => self.triple_clicked_;
<*
 Returns true if this widget was clicked this frame by the given mouse button `b`.

 This will NOT return true if the widget was "clicked" via some accessibility integration, or if the widget had
 keyboard focus and the user pressed Space/Enter. For that, use `clicked` instead.

 This will likewise ignore the press-and-hold action on touch screens. Use `secondary_clicked` instead to also
 detect that.
*>
fn bool Response.clicked_by(&self, PointerButton b) => self.clicked_[b.ordinal];
<*
 The pointer is hovering above this widget or the widget was clicked/tapped this frame.

 In contrast to `contains_pointer`, this will be `false` whenever some other widget is being dragged.
 `hovered` is always `false` for disabled widgets.

 While a widget is being clicked or dragged it is the only hovered widget, so this stays `true` even after the
 pointer moves off it. Together with how `dragged` resolves a press that leaves the widget, that means
 `hovered() || dragged()` holds for a whole press-drag-release gesture, which is what you want for highlighting
 something like a drag handle.
*>
fn bool Response.hovered(&self) => self.hovered_;
<*
 Returns true if the pointer is contained by the response rect, and no other widget is covering it.

 In contrast to `hovered`, this can be `true` even if some other widget is being dragged. This means it is useful
 for styling things like drag-and-drop targets. `contains_pointer` can also be `true` for disabled widgets.

 This is slightly different from `Ui.rect_contains_pointer` and the context's `rect_contains_pointer`, in that it
 also checks that no other widget is covering this response rectangle.
*>
fn bool Response.contains_pointer(&self) => self.contains_pointer_;
<* The widget is highlighted via a call to `highlight` or the context's `highlight_widget`. *>
fn bool Response.highlighted(&self) => self.highlighted_;
<*
 The widget is being dragged. To find out which button(s), use `dragged_by`.

 If the widget is only sensitive to drags, this is `true` as soon as the pointer presses down on it.
 If the widget also senses clicks, the press could be either, so the decision is postponed until whichever of these
 comes first: the pointer moves further than the max click distance, it is held longer than the max click duration,
 or it leaves the widget (a click has to be released on the widget, so once the pointer is outside, the gesture can
 only be a drag). While the decision is pending the pointer is still on the widget, so `hovered` is `true`
 throughout. If you want neither the delay nor the distinction, use `is_pointer_button_down_on`.

 If the widget is NOT sensitive to drags, this will always be `false`. DragValue senses drags; Label does not
 (unless you give it a sense). You can use `Response.interact` to sense more things after adding a widget.
*>
fn bool Response.dragged(&self) => self.dragged_;
<*
 Did a drag on this widget begin this frame?

 This is only true if the widget senses drags. If the widget also senses clicks, this will only become true if the
 pointer has moved a bit. This will only be true for a single frame.
*>
fn bool Response.drag_started(&self) => self.drag_started_;
<* The widget was being dragged, but now it has been released. *>
fn bool Response.drag_stopped(&self) => self.drag_stopped_;
<*
 Is the pointer button currently down on this widget? This is true if the pointer is pressing down or dragging a
 widget, even when dragging outside the widget.

 This could also be thought of as "is this widget being interacted with?".
 Unlike `dragged`, this is `true` from the press frame onwards, with no click-versus-drag decision window.
*>
fn bool Response.is_pointer_button_down_on(&self) => self.is_pointer_button_down_on_;
<*
 This widget has the keyboard focus (i.e. is receiving key presses).

 This function only returns true if the UI as a whole (e.g. window) also has the keyboard focus. That makes this
 function suitable for style choices, e.g. a thicker border around focused widgets.
*>
fn bool Response.has_focus(&self) => self.ctx.memory().has_focus(self.id);
<*
 The widget had keyboard focus and lost it, either because the user pressed tab or clicked somewhere else, or (in
 case of a TextEdit) because the user pressed enter.
*>
fn bool Response.lost_focus(&self) => self.ctx.memory().focus_id_last_frame == self.id && !self.has_focus();
<* True if this widget has keyboard focus this frame, but didn't last frame. *>
fn bool Response.gained_focus(&self) => self.ctx.memory().gained_focus(self.id);
<* Request that this widget get keyboard focus. *>
fn void Response.request_focus(&self) => self.ctx.memory().request_focus(self.id);
<* Surrender keyboard focus for this widget. *>
fn void Response.surrender_focus(&self) => self.ctx.memory().surrender_focus(self.id);
<*
 Was the underlying data changed?

 e.g. the slider was dragged, text was entered in a TextEdit etc. Always `false` for something like a Button.

 Can sometimes be `true` even though the data didn't change (e.g. if the user entered a character and erased it the
 same frame).

 This is not set if the view of the data was changed. For instance, moving the cursor in a TextEdit does not set
 this to `true`.

 Note that this can be `true` even if the user did not interact with the widget, for instance if an existing slider
 value was clamped to the given range.
*>
fn bool Response.changed(&self) => self.changed_;
<*
 Report that the data shown by this widget changed.

 This must be called by widgets that represent some mutable data, e.g. checkboxes, sliders etc.

 This should be called when the content changes, but not when the view does. So we call this when the text of a
 TextEdit changes, but not when the cursor changes.
*>
fn void Response.mark_changed(&self) => self.changed_ = true;
<*
 Highlight this widget, to make it look like it is hovered, even if it isn't (this pass and the next).
 Rust: `Response::highlight` (returns the response).

 The highlight takes one frame to take effect if you call this after the widget has been fully rendered.

 See also the context's `highlight_widget`.
*>
fn void Response.highlight(&self)
{
	self.ctx.highlight_widget(self.id);
	self.highlighted_ = true;
}

<* If dragged, how many points were we dragged in since last frame (in the coordinates of the widget's layer)? *>
fn Vec2 Response.drag_delta(&self)
{
	if (!self.dragged_) return vec2::ZERO;
	Vec2 delta = self.ctx.input().pointer.delta;
	if (try from_global = self.ctx.layer_transform_from_global(self.layer_id)) delta *= from_global.scaling;
	return delta;
}

<*
 The latest position of the pointer (mouse/touch) during an interaction with this widget.

 This follows the pointer as it moves during a drag; it is not necessarily where the click or drag started.
 For the global origin of an ongoing click or drag, use the pointer state's `press_origin` instead.

 Unlike the pointer state's `hover_pos`, this also returns the position of a touch when it is released.

 The position is in the coordinates of the widget's layer (see `Context.set_transform_layer`).

 Fails with `NO_POINTER` if the widget is not being interacted with.
 @return? NO_POINTER
*>
fn Pos2? Response.interact_pointer_pos(&self)
{
	if (!self.has_interact_pos) return NO_POINTER~;
	return self.interact_pointer_pos_;
}

<*
 If it is a good idea to show a tooltip, where is the pointer?

 Fails with `NO_POINTER` if the pointer is outside the response area.
 @return? NO_POINTER
*>
fn Pos2? Response.hover_pos(&self)
{
	if (!self.hovered_) return NO_POINTER~;
	Pos2 pos = self.ctx.input().pointer.hover_pos()!;
	if (try from_global = self.ctx.layer_transform_from_global(self.layer_id)) pos = from_global * pos;
	return pos;
}

<*
 `true` if there was a click outside the rect of this widget (e.g. to close a popup). Rust: `Response::clicked_elsewhere`.

 Clicks on widgets contained in this one count as clicks inside this widget, so that clicking a button in an area
 will not be considered as clicking "elsewhere" from the area.

 Clicks on other layers above this widget will be considered as clicking elsewhere.
*>
fn bool Response.clicked_elsewhere(&self)
{
	PointerState* p = &self.ctx.input().pointer;
	if (!p.any_click()) return false;
	if (self.contains_pointer_ || self.hovered_) return false;
	Pos2? pos = p.interact_pos();
	if (catch pos) return false; // clicked without a pointer, weird
	LayerId? layer_under_pointer = self.ctx.layer_id_at(pos);
	if (try layer_under_pointer)
	{
		if (layer_under_pointer.eq(self.layer_id)) return !self.interact_rect.contains(pos);
	}
	return true;
}

<* When hovered, use this icon for the mouse cursor. *>
fn Response Response.on_hover_cursor(self, CursorIcon icon)
{
	if (self.hovered_) self.ctx.set_cursor_icon(icon);
	return self;
}

<*
 Show this text if the widget was hovered (i.e. a tooltip).

 The text will not be visible if the widget is not enabled. For that, use `on_disabled_hover_text` instead.

 If you call this multiple times the tooltips will stack underneath the previous ones.
*>
fn Response Response.on_hover_text(self, String text)
{
	self.describe_for_accessibility(text);
	return self.on_hover_ui(&tooltip_text_ui, &text);
}

<*
 The contents of a text tooltip: `user` is a `String*`.
 Prevents `Area` auto-sizing from shrinking tooltips with dynamic content (https://github.com/emilk/egui/issues/5167).
*>
fn void tooltip_text_ui(Ui* ui, void* user) @private
{
	ui.set_max_width(ui.style.spacing.tooltip_width);
	ui.label(*(String*)user);
}

<*
 Show this UI if the widget was hovered (i.e. a tooltip).

 It will not be visible if the widget is not enabled. For that, use `on_disabled_hover_ui` instead.

 If you call this multiple times the tooltips will stack underneath the previous ones.

 The widget can contain interactive widgets, such as buttons and links. If so, it will stay open as the user moves
 their pointer over it. By default, the text of a tooltip is NOT selectable (i.e. interactive), but you can change
 this through the style's `selectable_labels` interaction setting.
*>
fn Response Response.on_hover_ui(self, UiFn add_contents, void* user = null)
{
	(void)tooltip::for_enabled(&self).show(add_contents, user);
	return self;
}

<* Show this text when hovering if the widget is disabled. *>
fn Response Response.on_disabled_hover_text(self, String text)
{
	return self.on_disabled_hover_ui(&tooltip_text_ui, &text);
}

<*
 A logical "or" operation: combine two responses, true if either was clicked/hovered/etc; the rect is the union.
 For instance `a.union_(b).hovered()` means "was either a or b hovered?".
 Rust: `Response::union` (`union` is a C3 keyword).

 The resulting id will come from the first (`self`) argument.

 You may not call `interact` on the resulting Response.
*>
fn Response Response.union_(self, Response other)
{
	Response r = self;
	r.rect = self.rect.union_(other.rect);
	r.interact_rect = self.interact_rect.union_(other.interact_rect);
	r.hovered_ |= other.hovered_;
	r.contains_pointer_ |= other.contains_pointer_;
	foreach (i, &clicked : r.clicked_) *clicked |= other.clicked_[i];
	r.fake_primary_clicked_ |= other.fake_primary_clicked_;
	r.double_clicked_ |= other.double_clicked_;
	r.drag_started_ |= other.drag_started_;
	r.dragged_ |= other.dragged_;
	r.drag_stopped_ |= other.drag_stopped_;
	r.is_pointer_button_down_on_ |= other.is_pointer_button_down_on_;
	r.long_touched_ |= other.long_touched_;
	r.changed_ |= other.changed_;
	// Rust: `flags: self.flags | other.flags` (and the union of the senses).
	r.sense = self.sense.union_(other.sense);
	r.enabled |= other.enabled;
	r.highlighted_ |= other.highlighted_;
	r.triple_clicked_ |= other.triple_clicked_;
	r.close_ |= other.close_;
	r.invisible_ &= other.invisible_; // VISIBLE | VISIBLE
	if (!r.has_interact_pos && other.has_interact_pos)
	{
		r.has_interact_pos = true;
		r.interact_pointer_pos_ = other.interact_pointer_pos_;
	}
	return r;
}

<*
 Returned when we wrap some ui-code and want to return both the results of the inner function and the ui as a whole
 (Rust: `InnerResponse<R>`). C3 lambdas return nothing through
 `UiFn`, so a closure writes its result through its `user` pointer, and `inner` is that same `user` pointer:
 `int* n = ui.horizontal(&count_widgets, &count).inner;`.
*>
struct InnerResponse
{
	<* What the user closure returned: the closure's `user` pointer, where it put its result. *>
	void* inner;
	<* The response of the area (of the whole container). *>
	Response response;
}

<* Like InnerResponse, but the body might not have run (e.g. a collapsed header). *>
struct CollapsingResponse
{
	Response header_response; // response of the header
	bool body_shown; // the body closure ran
	bool openness_nonzero; // the body is at least partly open
}

// ---------------------------------------------------------------------------
// More of Rust's `Response` API

<*
 The unique id of the parent Ui that hosts this widget (ID_NULL if unknown). Rust: `Response::parent_id`.

 Looks up the WidgetRect from the current (or previous) pass.
*>
fn Id Response.parent_id(&self)
{
	if (try w = self.ctx.widgets_cur.get(self.id)) return w.parent_id;
	if (try w = self.ctx.widgets_prev.get(self.id)) return w.parent_id;
	return ID_NULL;
}

<*
 Was this long-pressed on a touch screen (counts as a secondary click)? Usually you want to check
 `secondary_clicked` instead. Rust: `Response::long_touched`.
*>
fn bool Response.long_touched(&self) => self.long_touched_;
<* Returns true if this widget was double-clicked this frame by the given button `b`. Rust: `Response::double_clicked_by`. *>
fn bool Response.double_clicked_by(&self, PointerButton b)
	=> b == PRIMARY ? self.double_clicked_ : self.clicked_[b.ordinal] && self.ctx.input().pointer.button_double_clicked(b);
<* Returns true if this widget was triple-clicked this frame by the given button `b`. Rust: `Response::triple_clicked_by`. *>
fn bool Response.triple_clicked_by(&self, PointerButton b)
	=> b == PRIMARY ? self.triple_clicked_ : self.clicked_[b.ordinal] && self.ctx.input().pointer.button_triple_clicked(b);
<*
 Was this widget middle-clicked or clicked while holding down a modifier key ("open in a new tab")?
 Rust: `Response::clicked_with_open_in_background`.

 This is used by Hyperlink to check if a URL should be opened in a new tab.
*>
fn bool Response.clicked_with_open_in_background(&self) => self.middle_clicked() || (self.clicked() && self.ctx.input().modifiers.any_());
<*
 Was the widget visible (added to a visible Ui)? Rust: `Response::visible`.

 If `false`, it is not exposed to accessibility. See also `Ui.is_visible`.
*>
fn bool Response.visible(&self) => !self.invisible_;

<*
 Does this widget or any widget inside of it contain the pointer? Rust: `Response::container_contains_pointer`.

 This is meant for responses of containers, e.g. from `Ui.response` or `Ui.scope`: `contains_pointer` is `false`
 when a child widget is covering the pointer, while this returns `true`.

 Will return `false` if some other area is covering this layer.

 This calls the context's `rect_contains_pointer` with `interact_rect`.
*>
fn bool Response.container_contains_pointer(&self) => self.ctx.rect_contains_pointer(self.layer_id, self.interact_rect);
<*
 Is this widget or any widget inside of it hovered? Rust: `Response::container_hovered`.

 Like `container_contains_pointer`, but also `false` if anything is being dragged. See also `hovered`.
*>
fn bool Response.container_hovered(&self) => !@ok(self.ctx.dragged_id()) && self.container_contains_pointer();
<*
 Was this widget or any widget inside of it clicked with the primary button? Rust: `Response::container_clicked`.

 This is meant for responses of containers, e.g. from `Ui.response` or `Ui.scope`. Unlike `clicked`, this is `true`
 even if the click landed on a child widget. See also `container_contains_pointer`.
*>
fn bool Response.container_clicked(&self) => self.container_contains_pointer() && self.ctx.input().pointer.primary_clicked();
<*
 Was this widget or any widget inside of it clicked with the secondary button?
 Rust: `Response::container_secondary_clicked`.

 This is meant for responses of containers, e.g. from `Ui.response` or `Ui.scope`. Unlike `secondary_clicked`, this
 is `true` even if the click landed on a child widget. See also `container_contains_pointer`.
*>
fn bool Response.container_secondary_clicked(&self) => self.container_contains_pointer() && self.ctx.input().pointer.secondary_clicked();

<*
 How the keyboard focus got to this widget. Rust: `Response::focused_via`.

 Fails with `NOT_FOUND` if this widget doesn't have the focus.

 This is `NEXT` after Tab and `PREVIOUS` after Shift-Tab. It is `NONE` if the widget got the focus without a
 direction, such as by a click or `request_focus`.

 Use it together with `gained_focus` in a widget that has focusable parts of its own. It tells you whether to start
 at the first or the last part.
 @return? NOT_FOUND
*>
fn FocusDirection? Response.focused_via(&self)
{
	if (!self.has_focus()) return NOT_FOUND~;
	return self.ctx.memory().focused_via();
}

<*
 Did a drag on this widget by the button `b` begin this frame? Rust: `Response::drag_started_by`.

 This is only true if the widget senses drags. If the widget also senses clicks, this will only become true if the
 pointer has moved a bit. This will only be true for a single frame.
*>
fn bool Response.drag_started_by(&self, PointerButton b) => self.drag_started_ && self.ctx.input().pointer.button_down(b);
<* The widget is being dragged by the button `b`. See `dragged`. Rust: `Response::dragged_by`. *>
fn bool Response.dragged_by(&self, PointerButton b) => self.dragged_ && self.ctx.input().pointer.button_down(b);
<* The widget was being dragged by the button `b`, but now it has been released. Rust: `Response::drag_stopped_by`. *>
fn bool Response.drag_stopped_by(&self, PointerButton b) => self.drag_stopped_ && self.ctx.input().pointer.button_released(b);

<*
 If dragged, how many points have we been dragged since the start of the drag (in the widget's layer coordinates)?
 Rust: `Response::total_drag_delta`.
 @return? NOT_FOUND
*>
fn Vec2? Response.total_drag_delta(&self)
{
	if (!self.dragged_) return NOT_FOUND~;
	Vec2 delta = self.ctx.input().pointer.total_drag_delta() ?? NOT_FOUND~!;
	if (try from_global = self.ctx.layer_transform_from_global(self.layer_id)) delta *= from_global.scaling;
	return delta;
}

<*
 If dragged, how far did the mouse move since last frame? Rust: `Response::drag_motion`.

 This will use raw mouse movement if provided by the integration, otherwise will fall back to the pointer delta.

 Raw mouse movement is unaccelerated and unclamped by screen boundaries, and does not relate to any position on the
 screen. This may be useful in certain situations such as draggable values and 3D cameras, where screen position
 does not matter.
*>
fn Vec2 Response.drag_motion(&self)
{
	if (!self.dragged_) return vec2::ZERO;
	PointerState* p = &self.ctx.input().pointer;
	return p.motion() ?? p.delta;
}

<*
 If the user started dragging this widget this frame, store the payload (a copy) for drag-and-drop; show a grab
 cursor on hover if the widget doesn't sense clicks. Rust: `Response::dnd_set_drag_payload`.
*>
macro void Response.dnd_set_drag_payload(&self, payload)
{
	if (self.drag_started()) drag_and_drop::set_payload(self.ctx, payload);
	if (self.hovered() && !self.sense.click) self.ctx.set_cursor_icon(GRAB);
}

<*
 Drag-and-Drop: return what is being held over this widget, if any. Rust: `Response::dnd_hover_payload`.

 Only returns something if `contains_pointer` is true, and the user is drag-dropping something of type `$Type`.
 @return? NOT_FOUND
*>
macro Response.dnd_hover_payload(&self, $Type)
{
	if (!self.contains_pointer()) return ($Type*)NOT_FOUND~;
	return drag_and_drop::payload(self.ctx, $Type);
}

<*
 Drag-and-Drop: take what is being dropped onto this widget, if any. Rust: `Response::dnd_release_payload`.

 Only returns something if `contains_pointer` is true, the user is drag-dropping something of type `$Type`, and
 they released it this frame.
 @return? NOT_FOUND
*>
macro Response.dnd_release_payload(&self, $Type)
{
	if (!self.contains_pointer() || !self.ctx.input().pointer.any_released()) return ($Type)NOT_FOUND~;
	return drag_and_drop::take_payload(self.ctx, $Type);
}

<*
 The intrinsic / desired size of the widget. Rust: `Response::intrinsic_size`.

 This is the size that a non-wrapped, non-truncated, non-justified version of the widget would have.
 If this fails with `NOT_FOUND`, use `rect` instead.
 @return? NOT_FOUND
*>
fn Vec2? Response.intrinsic_size(&self)
{
	if (!self.has_intrinsic_size) return NOT_FOUND~;
	return self.intrinsic_size_;
}
<* Set the intrinsic / desired size of the widget. Rust: `Response::set_intrinsic_size`. *>
fn void Response.set_intrinsic_size(&self, Vec2 size)
{
	self.has_intrinsic_size = true;
	self.intrinsic_size_ = size;
}

<*
 Should the container be closed? Rust: `Response::should_close`.

 Will e.g. be set by calling `Ui.close` in a child Ui or by calling `set_close`.
*>
fn bool Response.should_close(&self) => self.close_;
<* Set the close flag. Can be used to e.g. signal that a container should be closed. Rust: `Response::set_close`. *>
fn void Response.set_close(&self) => self.close_ = true;

<* Show this UI when hovering if the widget is disabled. Rust: `Response::on_disabled_hover_ui`. *>
fn Response Response.on_disabled_hover_ui(self, UiFn add_contents, void* user = null)
{
	(void)tooltip::for_disabled(&self).show(add_contents, user);
	return self;
}

<*
 Like `on_hover_ui`, but show the ui next to cursor. Rust: `Response::on_hover_ui_at_pointer`.

 The tooltip follows the pointer (12 points away from it) while it moves over the widget.
*>
fn Response Response.on_hover_ui_at_pointer(self, UiFn add_contents, void* user = null)
{
	(void)tooltip::for_enabled(&self).at_pointer().gap(12.0f).show(add_contents, user);
	return self;
}

<* Like `on_hover_text`, but show the text next to cursor. Rust: `Response::on_hover_text_at_pointer`. *>
fn Response Response.on_hover_text_at_pointer(self, String text)
{
	return self.on_hover_ui_at_pointer(&tooltip_text_ui, &text);
}

<*
 Like `on_disabled_hover_ui`, but show the ui next to cursor, following it.
 Port addition (Rust only has the enabled variant): `Tooltip::for_disabled(..).at_pointer().gap(12.0)`.
*>
fn Response Response.on_disabled_hover_ui_at_pointer(self, UiFn add_contents, void* user = null)
{
	(void)tooltip::for_disabled(&self).at_pointer().gap(12.0f).show(add_contents, user);
	return self;
}

<* Like `on_disabled_hover_text`, but show the text next to cursor, following it. Port addition, see `on_disabled_hover_ui_at_pointer`. *>
fn Response Response.on_disabled_hover_text_at_pointer(self, String text)
{
	return self.on_disabled_hover_ui_at_pointer(&tooltip_text_ui, &text);
}

<* Was the tooltip open last frame? Rust: `Response::is_tooltip_open`. *>
fn bool Response.is_tooltip_open(&self) => tooltip::was_tooltip_open_last_frame(self.ctx, self.id);

<* When hovered or dragged, use this icon for the mouse cursor. Rust: `Response::on_hover_and_drag_cursor`. *>
fn Response Response.on_hover_and_drag_cursor(self, CursorIcon icon)
{
	if (self.hovered_ || self.dragged_) self.ctx.set_cursor_icon(icon);
	return self;
}

<*
 Sense more interactions (e.g. sense clicks on a Response returned from a label), with the senses added to the
 widget's. Rust: `Response::interact`.

 The interaction will occur on the same plane as the original widget, i.e. if the response was from a widget behind
 a button, the interaction will also be behind that button. egui gives priority to the last added widget (the one on
 top gets clicked first).

 Note that this call will not add any hover-effects to the widget, so when possible it is better to give the widget a
 sense instead.

 Using this method on a Response that is the result of calling `union_` on multiple Responses is undefined behavior.
*>
fn Response Response.interact(&self, Sense sense)
{
	Id parent = self.parent_id();
	Response r = self.ctx.interact(self.interact_rect, self.layer_id, self.id, self.rect, self.sense.union_(sense), self.enabled, !self.invisible_);
	self.ctx.set_widget_parent(self.id, parent);
	r.interact_rect = self.interact_rect;
	r.invisible_ = self.invisible_;
	return r;
}

<*
 Like `scroll_to_me` (adjust the scroll position until this widget becomes visible), but allows you to specify the
 scroll animation (see `Ui.scroll_to_rect_animation`). Rust: `Response::scroll_to_me_animation`.
*>
fn void Response.scroll_to_me_animation(&self, Align* align, ScrollAnimation animation) => set_scroll_target(self.ctx, self.rect, align, &animation);

<*
 For accessibility: report what happened to the widget (for screen readers and the debug overlays): an output event
 if it was clicked, focused or changed, else just register its info. Rust: `Response::widget_info`.

 Call after interacting and potential calls to `mark_changed`.
*>
fn void Response.widget_info(&self, WidgetInfoFn make_info, void* user = null)
{
	OutputEventKind kind;
	if (self.clicked())
	{
		kind = CLICKED;
	}
	else if (self.double_clicked())
	{
		kind = DOUBLE_CLICKED;
	}
	else if (self.triple_clicked())
	{
		kind = TRIPLE_CLICKED;
	}
	else if (self.gained_focus())
	{
		kind = FOCUS_GAINED;
	}
	else if (self.changed())
	{
		kind = VALUE_CHANGED;
	}
	else
	{
		if (AccessKitNode* builder = self.ctx.accesskit_node_builder(self.id))
		{
			self.fill_accesskit_node_from_widget_info(builder, make_info(user));
		}
		self.ctx.register_widget_info(self.id, make_info, user);
		return;
	}
	self.output_event({ kind, make_info(user) });
}

<* Send an output event about this widget (and register its info). Rust: `Response::output_event`. *>
fn void Response.output_event(&self, OutputEvent event)
{
	if (AccessKitNode* builder = self.ctx.accesskit_node_builder(self.id))
	{
		self.fill_accesskit_node_from_widget_info(builder, event.info);
	}
	if (self.ctx.keeps_widget_info(self.id)) self.ctx.widgets_cur.set_info(self.id, event.info);
	PlatformOutput* o = self.ctx.output();
	if (!o.events.allocator) o.events.init(self.ctx.frame_alloc.ptr ? self.ctx.frame_alloc : tmem);
	o.events.push(event);
}

<* Returns whether a context menu is currently open for this widget. See `context_menu`. Rust: `Response::context_menu_opened`. *>
fn bool Response.context_menu_opened(&self) => self.ctx.memory().is_popup_open(self.id.with("__context_menu"));

<*
 Show a context menu on secondary clicks anywhere within this widget, even if the click landed on a child widget
 that senses clicks; closes on a primary click. Rust: `Response::container_context_menu`.

 This is meant for responses of containers, e.g. from `Ui.response` or `Ui.scope`. Unlike `context_menu`, the
 container does not need to sense clicks itself. See also `container_secondary_clicked`.
*>
fn void Response.container_context_menu(&self, UiFn add_contents, void* user = null)
{
	Response r = *self;
	if (self.container_secondary_clicked())
	{
		r.clicked_[PointerButton.SECONDARY.ordinal] = true;
	}
	else if (self.container_clicked())
	{
		self.ctx.memory().close_popup();
	}
	r.context_menu(add_contents, user);
}

<*
 Draw a debug rectangle over the response displaying the response's id and whether it is enabled and/or hovered.
 Rust: `Response::paint_debug_info`.

 This function is intended for debugging purposes and can be useful, for example, in case of widget id instability.

 Color code: blue: enabled but not hovered; green: hovered; red: disabled.
*>
fn void Response.paint_debug_info(&self)
{
	Color32 color = self.hovered_ ? color32::DARK_GREEN : self.enabled ? color32::BLUE : color32::RED;
	self.ctx.debug_painter().debug_rect(self.rect, color, string::tformat("%s", self.id.short_debug_format()));
}

<* Returns a response with a modified `rect`. Rust: `Response::with_new_rect`. *>
fn Response Response.with_new_rect(self, Rect rect)
{
	self.rect = rect;
	return self;
}

<*
 A bit set for various boolean properties of `Response`. Rust: `egui::response::Flags` (hidden in Rust; here
 computed from the fields).
*>
bitstruct Flags : ushort
{
	<* Was the widget enabled? If `false`, there was no interaction attempted (not even hover). *>
	bool enabled : 0;
	<* The pointer is above this widget with no other blocking it. *>
	bool contains_pointer : 1;
	<* The pointer is hovering above this widget or the widget was clicked/tapped this frame. *>
	bool hovered : 2;
	<* The widget is highlighted via a call to `Response.highlight` or the context's `highlight_widget`. *>
	bool highlighted : 3;
	<*
	 This widget was clicked this frame. Which pointer and how many times we don't know, and ask the input state about
	 at runtime. This is only set to true if the widget was clicked by an actual mouse.
	*>
	bool clicked : 4;
	<*
	 This widget should act as if clicked due to something else than a click. This is set to true if the widget has
	 keyboard focus and the user hit the Space or Enter key.
	*>
	bool fake_primary_clicked : 5;
	<* This widget was long-pressed on a touch screen to simulate a secondary click. *>
	bool long_touched : 6;
	<* The widget started being dragged this frame. *>
	bool drag_started : 7;
	<* The widget is being dragged. *>
	bool dragged : 8;
	<* The widget was being dragged, but now it has been released. *>
	bool drag_stopped : 9;
	<* Is the pointer button currently down on this widget? True if the pointer is pressing down or dragging a widget. *>
	bool is_pointer_button_down_on : 10;
	<*
	 Was the underlying data changed? e.g. the slider was dragged, text was entered in a TextEdit etc. Always `false`
	 for something like a Button. Note that this can be `true` even if the user did not interact with the widget, for
	 instance if an existing slider value was clamped to the given range.
	*>
	bool changed : 11;
	<* Should this container be closed? *>
	bool close : 12;
	<* Was the widget visible? If `false`, it is not exposed to accessibility. *>
	bool visible : 13;
}

<* The interaction flags of this response. Rust: `Response::flags` (a hidden field). *>
fn Flags Response.flags(&self)
{
	bool any_click = false;
	foreach (c : self.clicked_) any_click |= c;
	return {
		.enabled = self.enabled, .contains_pointer = self.contains_pointer_, .hovered = self.hovered_,
		.highlighted = self.highlighted_, .clicked = any_click, .fake_primary_clicked = self.fake_primary_clicked_, .long_touched = self.long_touched_,
		.drag_started = self.drag_started_, .dragged = self.dragged_, .drag_stopped = self.drag_stopped_,
		.is_pointer_button_down_on = self.is_pointer_button_down_on_, .changed = self.changed_, .close = self.close_,
		.visible = !self.invisible_,
	};
}

<* Constructors of `InnerResponse` (Rust: `InnerResponse::...`). *>
module egui::inner_response;
import egui;

<* An InnerResponse from the closure's result pointer and the container's response. Rust: `InnerResponse::new`. *>
fn InnerResponse new(void* inner, Response response) => { inner, response };
