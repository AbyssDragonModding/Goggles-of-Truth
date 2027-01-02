<*
 Window states which tells floating tabs how to be displayed inside their window
 (egui_dock/src/dock_state/window_state.rs).
*>
module egui_dock;
import egui, emath, std::math @norecurse;

<*
 The state of a `Surface` of kind `WINDOW`.

 Doubles as a handle for the surface, allowing the user to set its size and position.

 The fields are private in Rust; here they are public, but use the methods.
 Rust's `Option<T>` fields are `has_x` + `x`.
*>
struct WindowState
{
	<* The `Rect` that this window was last taking up (`has_screen_rect`). *>
	bool has_screen_rect;
	Rect screen_rect;
	<* Was this window dragged in the last frame? (Rust: the private field `dragged`; read it with `dragged()`.) *>
	bool dragged_;
	<* The next position this window should be set to next frame (`has_next_position`). *>
	bool has_next_position;
	Pos2 next_position_;
	<* The next size this window should be set to next frame (`has_next_size`). *>
	bool has_next_size;
	Vec2 next_size_;
	<* The height of the window before it was fully collapsed (`has_expanded_height`). *>
	bool has_expanded_height;
	float expanded_height_;
	<* True the first frame this window is drawn; handles expanding after being fully collapsed, etc. *>
	bool new;
	<* True if the window is minimized. *>
	bool minimized;

	<*
	 C3 extension (`DockArea.windows_leave_bounds`): the window has left the root viewport and is shown in a native
	 viewport (an OS window) of its own. Read it with `is_native()`; saved by `DockState.to_text`.
	*>
	bool native;
	<*
	 C3 extension: the window's outer rect in desktop points (the root viewport's content starts at its
	 `ViewportInfo.inner_rect.min`), while it is native (`has_desktop_rect`). Read it with `desktop_rect()`.
	*>
	bool has_desktop_rect;
	Rect desktop_rect_;
	<*
	 C3 extension: the id of the window's native viewport (`has_viewport_id`), assigned the first time it leaves the
	 root viewport and kept for the life of the window, so it does not change with the window's `SurfaceIndex`.
	 Read it with `viewport_id()`.
	*>
	bool has_viewport_id;
	ViewportId viewport_id_;
	<* C3 extension: the rect last given to the native viewport (`has_native_shown`), to send only what changed. *>
	bool has_native_shown;
	Rect native_shown;
	<* C3 extension: the move or resize of the native window in progress, if any. *>
	NativeGrab native_grab;
	<*
	 C3 extension: the window's rect in the root viewport's points the last time it was embedded, kept inside
	 `window_bounds` (`has_embedded_rect`). Where `set_embedded` puts it back.
	*>
	bool has_embedded_rect;
	Rect embedded_rect;
	<* C3 extension: `set_embedded` was called; the `DockArea` embeds the window on its next frame. *>
	bool embed_requested;
	<*
	 C3 extension (`DockArea.native_windows_placed_by_system`): the window was torn off the root viewport by a drag;
	 its viewport is sent `StartDrag` on its first frame if the button is still down.
	*>
	bool native_start_drag;
	<*
	 C3 extension (`DockArea.windows_leave_bounds`): the window is native (e.g. loaded so by `DockState.from_text`)
	 but native viewports are not available yet (the integration may only get them a few frames after start). It is
	 shown embedded meanwhile, at its desktop rect's position, and goes native again at `desktop_rect_` as soon as
	 they are, unless it is moved by hand before that (or `set_embedded` / `set_native` is called). Saved by
	 `DockState.to_text` as native. Read it with `is_waiting_to_go_native()`.
	*>
	bool native_waiting;
}

<* What a `NativeGrab` does (C3 extension, `DockArea.windows_leave_bounds`). *>
enum NativeGrabKind : char
{
	NONE,
	MOVE,
	RESIZE,
}

<*
 A move or resize of a native window in progress (C3 extension, `DockArea.windows_leave_bounds`). It follows the
 pointer of the viewport `driver`, the one that holds the mouse button: the root viewport for a drag that started
 while the window was still embedded, else the window's own viewport. Positions are in desktop points.
*>
struct NativeGrab
{
	NativeGrabKind kind;
	ViewportId driver;
	<* `MOVE`: the grabbed point of the window (pointer minus window min). *>
	Vec2 offset;
	<* `RESIZE`: the pointer and the window rect when the resize started. *>
	Pos2 start_pointer;
	Rect start_rect;
	<* `RESIZE`: which edges follow the pointer. *>
	bool west;
	bool east;
	bool north;
	bool south;
}

<*
 C3 extension (`DockArea.windows_leave_bounds`): is this window shown in a native viewport of its own, outside the
 root viewport?
*>
fn bool WindowState.is_native(&self) => self.native;

<*
 C3 extension: the window's outer rect in desktop points while it is native (see `DockArea.windows_leave_bounds`).
 @return? NOT_FOUND : "the window is not native"
*>
fn Rect? WindowState.desktop_rect(&self)
{
	if (!self.native || !self.has_desktop_rect) return NOT_FOUND~;
	return self.desktop_rect_;
}

<*
 C3 extension: the id of the window's native viewport (see `DockArea.windows_leave_bounds`).
 @return? NOT_FOUND : "the window has never been native"
*>
fn ViewportId? WindowState.viewport_id(&self)
{
	if (!self.has_viewport_id) return NOT_FOUND~;
	return self.viewport_id_;
}

<* C3 extension: the smallest outer size a native window is resized to (`DockArea.windows_leave_bounds`). *>
const Vec2 NATIVE_WINDOW_MIN_SIZE = { 64, 48 };

<*
 C3 extension (`DockArea.windows_leave_bounds`): move or resize the native window with the pointer of `input`, the
 input of the grab's driver viewport, whose content starts at `origin` on the desktop. The grab ends when the
 primary button is up. Only a pass in which the pointer moved counts: after the OS window moved, the pointer's last
 position in its own points is stale until the next pointer event.
*>
fn void WindowState.drive_native_grab(&self, InputState* input, Pos2 origin)
{
	NativeGrab* g = &self.native_grab;
	if (g.kind == NONE) return;
	if (!input.pointer.primary_down())
	{
		*g = {};
		return;
	}
	if (input.pointer.delta.x == 0 && input.pointer.delta.y == 0) return;
	Pos2? hover = input.pointer.hover_pos();
	if (catch hover) return;
	Pos2 pointer = origin + hover;
	switch (g.kind)
	{
		case NONE:
			break;
		case MOVE:
			self.desktop_rect_ = rect::from_min_size(pointer - g.offset, self.desktop_rect_.size());
		case RESIZE:
			Vec2 d = pointer - g.start_pointer;
			Rect r = g.start_rect;
			Vec2 min_size = NATIVE_WINDOW_MIN_SIZE;
			if (g.west) r.min.x = math::min(r.min.x + d.x, r.max.x - min_size.x);
			if (g.east) r.max.x = math::max(r.max.x + d.x, r.min.x + min_size.x);
			if (g.north) r.min.y = math::min(r.min.y + d.y, r.max.y - min_size.y);
			if (g.south) r.max.y = math::max(r.max.y + d.y, r.min.y + min_size.y);
			self.desktop_rect_ = r;
	}
}

<*
 C3 extension: show the window in a native viewport at `desktop_rect` (its outer rect, in desktop points) from the
 next frame on, when the `DockArea` has `windows_leave_bounds(true)` and native viewports are available (else it
 is embedded again at the matching position). A window fully inside the root viewport is embedded again. A pending
 `set_position` / `set_size` is dropped (set after this, they move / resize the native window, in the root viewport's
 points).
*>
fn WindowState* WindowState.set_native(&self, Rect desktop_rect)
{
	self.has_next_position = false;
	self.has_next_size = false;
	self.native = true;
	self.has_desktop_rect = true;
	self.desktop_rect_ = desktop_rect;
	self.has_native_shown = false;
	self.native_grab = {};
	self.embed_requested = false;
	self.native_start_drag = false;
	self.native_waiting = false;
	return self;
}

<*
 C3 extension (`DockArea.windows_leave_bounds`): is the window native but shown embedded until native viewports
 become available? See `native_waiting`.
*>
fn bool WindowState.is_waiting_to_go_native(&self) => self.native_waiting;

<*
 C3 extension (`DockArea.windows_leave_bounds`): show the native window embedded in the root viewport again from the
 next frame on, at its last embedded rect (else where its desktop rect is in the root viewport), kept inside the dock's
 `window_bounds`. This is what closing a native window from the desktop does with
 `DockArea.native_windows_placed_by_system`. Does nothing to a window that is not native.
*>
fn WindowState* WindowState.set_embedded(&self)
{
	self.native_waiting = false; // stays embedded, even when native viewports become available
	if (!self.native) return self;
	self.native = false;
	self.has_native_shown = false;
	self.native_grab = {};
	self.native_start_drag = false;
	self.embed_requested = true;
	return self;
}

<* `r` moved (not resized, unless it is larger) so that it lies inside `bounds`. *>
fn Rect keep_inside(Rect r, Rect bounds)
{
	Vec2 size = { math::min(r.width(), bounds.width()), math::min(r.height(), bounds.height()) };
	Pos2 min = r.min;
	min.x = math::max(math::min(min.x, bounds.max.x - size.x), bounds.min.x);
	min.y = math::max(math::min(min.y, bounds.max.y - size.y), bounds.min.y);
	return rect::from_min_size(min, size);
}

<* Set the position for this window in screen coordinates. *>
fn WindowState* WindowState.set_position(&self, Pos2 position)
{
	self.has_next_position = true;
	self.next_position_ = position;
	return self;
}

<* Set the size of this window in egui points. *>
fn WindowState* WindowState.set_size(&self, Vec2 size)
{
	self.has_next_size = true;
	self.next_size_ = size;
	return self;
}

<*
 Get the `Rect` which this window occupies.
 If this window hasn't been shown before, this will be `rect::NOTHING`.
*>
fn Rect WindowState.rect(&self) => self.has_screen_rect ? self.screen_rect : rect::NOTHING;

<* Returns if this window is currently being dragged or not. *>
fn bool WindowState.dragged(&self) => self.dragged_;

<* Set the height of this window when it is expanded (Rust: `pub(crate)`). *>
fn WindowState* WindowState.set_expanded_height(&self, float height)
{
	self.has_expanded_height = true;
	self.expanded_height_ = height;
	return self;
}

<* Rust: `pub(crate) set_new`. *>
fn WindowState* WindowState.set_new(&self, bool new)
{
	self.new = new;
	return self;
}

<* Take the position set with `set_position`, if any (Rust: `pub(crate) next_position`, `Option::take`). *>
fn Pos2? WindowState.next_position(&self)
{
	if (!self.has_next_position) return NOT_FOUND~;
	self.has_next_position = false;
	return self.next_position_;
}

<* Take the size set with `set_size`, if any (Rust: `pub(crate) next_size`, `Option::take`). *>
fn Vec2? WindowState.next_size(&self)
{
	if (!self.has_next_size) return NOT_FOUND~;
	self.has_next_size = false;
	return self.next_size_;
}

<* Take the height set with `set_expanded_height`, if any (Rust: `pub(crate) expanded_height`, `Option::take`). *>
fn float? WindowState.expanded_height(&self)
{
	if (!self.has_expanded_height) return NOT_FOUND~;
	self.has_expanded_height = false;
	return self.expanded_height_;
}

<* Rust: `pub(crate) toggle_minimized`. *>
fn void WindowState.toggle_minimized(&self) => self.minimized = !self.minimized;

<* Rust: `pub(crate) is_minimized`. *>
fn bool WindowState.is_minimized(&self) => self.minimized;

<*
 The `egui::Window` (no title bar, constrained to `bounds`) that shows this window surface, with the pending
 position / size applied once (Rust: `pub(crate) create_window`; its `'static` means the `open` field is always
 `None`).
*>
fn egui::Window WindowState.create_window(&self, Id id, Rect bounds, float frame_height, bool constrain = true)
{
	bool new = self.new;
	egui::Window window_constructor = egui::window::new("").id(id).title_bar(false);
	// C3: `constrain = false` (`DockArea.windows_leave_bounds`) lets the window be dragged past `bounds`.
	window_constructor = constrain ? window_constructor.constrain_to(bounds) : window_constructor.constrain(false);
	if (try position = self.next_position()) window_constructor = window_constructor.current_pos(position);
	if (try size = self.next_size()) window_constructor = window_constructor.fixed_size(size);
	// Reset the height of the window if it is now expanded
	if (new)
	{
		if (try height = self.expanded_height())
		{
			float h = height + frame_height;
			window_constructor = window_constructor.max_height(h).min_height(h);
		}
	}
	self.new = false;
	return window_constructor;
}

module egui_dock::window_state;
import egui_dock;

<* Create a default window state (Rust: `pub(crate) WindowState::new`). *>
fn WindowState new() => default_();

<* Rust: `Default for WindowState`: nothing set, `new` is true. *>
fn WindowState default_() => { .new = true };
