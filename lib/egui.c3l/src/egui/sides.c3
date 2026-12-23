<*
 Sides: put some widgets on the left and some on the right of one row (egui/src/containers/sides.rs).

   sides::new().show(ui, fn (Ui* ui, void* d) { ui.label("Left"); }, null,
                         fn (Ui* ui, void* d) { ui.button("Right"); }, null);
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* What `Sides` does when there isn't enough room for both sides. Rust: `egui::containers::sides::SidesKind` (private). *>
enum SidesKind : char
{
	EXTEND,       // grow the row (the default)
	SHRINK_LEFT,  // the left side gets what the right side leaves
	SHRINK_RIGHT, // the right side gets what the left side leaves
}

<*
 Put some widgets on the left and right sides of a Ui. Rust: `egui::containers::Sides`.

 The width of the gap between them is dynamic, based on the max width of the parent Ui.
 When the parent is being auto-sized (`Ui.is_sizing_pass`) the gap will be as small as possible.

 If the parent is not wide enough to fit all widgets, the parent will be expanded to the right.

 The left widgets are added left-to-right. The right widgets are added right-to-left.

 Which side is first depends on the configuration: with `extend` or `shrink_right` the left widgets are added first,
 with `shrink_left` the right widgets are added first.
*>
struct Sides
{
	bool has_height;          // is `height_` set
	float height_;            // height of the row (default: `spacing.interact_size.y`)
	bool has_spacing;         // is `spacing_` set
	float spacing_;           // minimum gap between the sides (default: `spacing.item_spacing.x`)
	SidesKind kind;           // what to do when out of space
	bool has_wrap_mode;       // is `wrap_mode_` set
	TextWrapMode wrap_mode_;  // text wrapping of the shrinking side
}

<*
 The minimum height of the sides. Rust: `Sides::height`.

 The content will be centered vertically within this height. The default height is `spacing.interact_size.y`.
*>
fn Sides Sides.height(self, float height) { self.has_height = true; self.height_ = height; return self; }
<*
 The horizontal spacing between the left and right Uis. Rust: `Sides::spacing`.

 This is the minimum gap. The default is `spacing.item_spacing.x`.
*>
fn Sides Sides.spacing(self, float spacing) { self.has_spacing = true; self.spacing_ = spacing; return self; }
<*
 Try to shrink widgets on the left side. Rust: `Sides::shrink_left`.

 Right widgets will be added first. The left Ui's max rect will be limited to the remaining space.
*>
fn Sides Sides.shrink_left(self) { self.kind = SHRINK_LEFT; return self; }
<*
 Try to shrink widgets on the right side. Rust: `Sides::shrink_right`.

 Left widgets will be added first. The right Ui's max rect will be limited to the remaining space.
*>
fn Sides Sides.shrink_right(self) { self.kind = SHRINK_RIGHT; return self; }
<*
 Extend the left and right sides to fill the available space (growing the row when they don't fit). Rust: `Sides::extend`.

 This is the default behavior. The left widgets will be added first, followed by the right widgets.
*>
fn Sides Sides.extend(self) { self.kind = EXTEND; return self; }
<*
 The text wrap mode for the shrinking side. Rust: `Sides::wrap_mode`.

 Does nothing if `extend` is used (the default).
*>
fn Sides Sides.wrap_mode(self, TextWrapMode wrap_mode) { self.has_wrap_mode = true; self.wrap_mode_ = wrap_mode; return self; }
<*
 Truncate the text on the shrinking side. Rust: `Sides::truncate`.

 This is a shortcut for `wrap_mode`. Does nothing if `extend` is used (the default).
*>
fn Sides Sides.truncate(self) => self.wrap_mode(TRUNCATE);
<*
 Wrap the text on the shrinking side. Rust: `Sides::wrap`.

 This is a shortcut for `wrap_mode`. Does nothing if `extend` is used (the default).
*>
fn Sides Sides.wrap(self) => self.wrap_mode(WRAP);

<*
 Show the two sides: `add_left(ui, user_left)` left to right from the left edge, `add_right(ui, user_right)`
 right to left from the right edge. Rust: `Sides::show` (returns the closures' results: here through the user
 pointers).
*>
fn void Sides.show(self, Ui* ui, UiFn add_left, void* user_left, UiFn add_right, void* user_right)
{
	float height = self.has_height ? self.height_ : ui.style.spacing.interact_size.y;
	float spacing = self.has_spacing ? self.spacing_ : ui.style.spacing.item_spacing.x;
	Rect top_rect = ui.available_rect_before_wrap();
	top_rect.max.y = top_rect.min.y + height;
	SidesKind kind = self.kind;
	bool has_wrap_mode = self.has_wrap_mode;
	if (ui.is_sizing_pass())
	{
		kind = EXTEND;
		has_wrap_mode = false;
	}
	switch (kind)
	{
		case SHRINK_LEFT:
		{
			Rect right_rect = sides_create_ui(ui, top_rect, layout::right_to_left(CENTER), add_right, user_right, false, self.wrap_mode_);
			float available_width = top_rect.width() - right_rect.width() - spacing;
			Rect left_rect_constraint = top_rect.with_max_x(top_rect.min.x + math::max(available_width, 0.0f));
			Rect left_rect = sides_create_ui(ui, left_rect_constraint, layout::left_to_right(CENTER), add_left, user_left, has_wrap_mode, self.wrap_mode_);
			ui.advance_cursor_after_rect(left_rect.union_(right_rect));
		}
		case SHRINK_RIGHT:
		{
			Rect left_rect = sides_create_ui(ui, top_rect, layout::left_to_right(CENTER), add_left, user_left, false, self.wrap_mode_);
			Rect right_rect_constraint = top_rect.with_min_x(left_rect.max.x + spacing);
			Rect right_rect = sides_create_ui(ui, right_rect_constraint, layout::right_to_left(CENTER), add_right, user_right, has_wrap_mode, self.wrap_mode_);
			ui.advance_cursor_after_rect(left_rect.union_(right_rect));
		}
		case EXTEND:
		{
			Rect left_rect = sides_create_ui(ui, top_rect, layout::left_to_right(CENTER), add_left, user_left, false, self.wrap_mode_);
			Rect right_max_rect = top_rect.with_min_x(left_rect.max.x);
			Rect right_rect = sides_create_ui(ui, right_max_rect, layout::right_to_left(CENTER), add_right, user_right, false, self.wrap_mode_);
			Rect final_rect = left_rect.union_(right_rect);
			float min_width = left_rect.width() + spacing + right_rect.width();
			if (ui.is_sizing_pass())
			{
				final_rect.max.x = left_rect.min.x + min_width;
			}
			else
			{
				final_rect.max.x = math::max(final_rect.max.x, left_rect.min.x + min_width);
			}
			ui.advance_cursor_after_rect(final_rect);
		}
	}
}

<* One side of `Sides.show`: a child Ui at `max_rect`; returns its min rect. Rust: `Sides::create_ui`. *>
fn Rect sides_create_ui(Ui* ui, Rect max_rect, Layout layout, UiFn add_content, void* user, bool has_wrap_mode, TextWrapMode wrap_mode) @private
{
	Ui child_ui = ui.new_child(ui_builder::new().max_rect(max_rect).layout(layout));
	if (has_wrap_mode)
	{
		child_ui.style.has_wrap_mode = true;
		child_ui.style.wrap_mode = wrap_mode;
		Rect clip_rect = child_ui.clip_rect();
		if (layout.main_dir == RIGHT_TO_LEFT)
		{
			clip_rect.min.x = math::max(clip_rect.min.x, max_rect.min.x);
		}
		else
		{
			clip_rect.max.x = math::min(clip_rect.max.x, max_rect.max.x);
		}
		child_ui.set_clip_rect(clip_rect);
	}
	add_content(&child_ui, user);
	ui.close_menu_requested |= child_ui.close_menu_requested;
	child_ui.remember_min_rect();
	return child_ui.min_rect();
}

<* Constructors of `Sides` (Rust: `Sides::...`). *>
module egui::sides;
import egui;

<* Sides with default settings (extend). Rust: `Sides::new`. *>
fn Sides new() => {};
