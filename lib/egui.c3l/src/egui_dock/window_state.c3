<*
 Window states which tells floating tabs how to be displayed inside their window
 (egui_dock/src/dock_state/window_state.rs).
*>
module egui_dock;
import egui, emath;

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
	<* Was this window dragged in the last frame? *>
	bool dragged;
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
fn bool WindowState.get_dragged(&self) => self.dragged;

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
fn egui::Window WindowState.create_window(&self, Id id, Rect bounds, float frame_height)
{
	bool new = self.new;
	egui::Window window_constructor = egui::window::new("").id(id).constrain_to(bounds).title_bar(false);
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
