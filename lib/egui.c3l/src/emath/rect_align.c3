<* Positioning a rectangle relative to another, e.g. a popup next to a button (Rust: `emath::RectAlign`). *>
module emath;

<*
 Position a child `Rect` relative to a parent `Rect` (Rust: `RectAlign`).

 The corner from `child` on the new rect will be aligned to the corner from `parent` on the original rect.
 Rust's `parent()` / `child()` getters are the fields.

 There are helper constants for the 12 common menu positions (in `emath::rect_align`, the default is
 `BOTTOM_START`):
 ```
              ┌───────────┐  ┌────────┐  ┌─────────┐
              │ TOP_START │  │  TOP   │  │ TOP_END │
              └───────────┘  └────────┘  └─────────┘
 ┌──────────┐ ┌────────────────────────────────────┐ ┌───────────┐
 │LEFT_START│ │                                    │ │RIGHT_START│
 └──────────┘ │                                    │ └───────────┘
 ┌──────────┐ │                                    │ ┌───────────┐
 │   LEFT   │ │             some_rect              │ │   RIGHT   │
 └──────────┘ │                                    │ └───────────┘
 ┌──────────┐ │                                    │ ┌───────────┐
 │ LEFT_END │ │                                    │ │ RIGHT_END │
 └──────────┘ └────────────────────────────────────┘ └───────────┘
              ┌────────────┐  ┌──────┐  ┌──────────┐
              │BOTTOM_START│  │BOTTOM│  │BOTTOM_END│
              └────────────┘  └──────┘  └──────────┘
 ```
*>
struct RectAlign
{
	<* The alignment in the parent (original) rect. *>
	Align2 parent;
	<* The alignment in the child (new) rect. *>
	Align2 child;
}

<* Calculate the child rect based on a size and some optional gap (Rust: `RectAlign::align_rect`). *>
fn Rect RectAlign.align_rect(&self, Rect* parent_rect, Vec2 size, float gap)
{
	Pos2 anchor = self.anchor(parent_rect, gap);
	return self.child.anchor_size(anchor, size);
}

<*
 Returns an `Align2` and a position that you can e.g. use with an `Area`'s fixed position and pivot
 to align the `Area` to some rect (Rust: `RectAlign::pivot_pos`, which returns the tuple `(Align2, Pos2)`;
 here the point is written to `pos`).
*>
fn Align2 RectAlign.pivot_pos(&self, Rect* parent_rect, float gap, Pos2* pos)
{
	*pos = self.anchor(parent_rect, gap);
	return self.child;
}

<*
 Returns a sign vector (-1, 0 or 1 in each direction) that can be used as an offset to the
 child rect, creating a gap between the rects while keeping the edges aligned (Rust: `RectAlign::gap_vector`).
*>
fn Vec2 RectAlign.gap_vector(&self)
{
	Vec2 gap = -self.child.to_sign();
	if (self.eq(rect_align::TOP_START) || self.eq(rect_align::TOP_END) || self.eq(rect_align::BOTTOM_START) || self.eq(rect_align::BOTTOM_END))
	{
		gap.x = 0.0f;
	}
	else if (self.eq(rect_align::LEFT_START) || self.eq(rect_align::LEFT_END) || self.eq(rect_align::RIGHT_START) || self.eq(rect_align::RIGHT_END))
	{
		gap.y = 0.0f;
	}
	return gap;
}

<* Calculate the anchor point for the child rect, based on the parent rect and an optional gap (Rust: `RectAlign::anchor`). *>
fn Pos2 RectAlign.anchor(&self, Rect* parent_rect, float gap) => self.parent.pos_in_rect(parent_rect) + self.gap_vector() * gap;

<* Flip the alignment on the x-axis (Rust: `RectAlign::flipped_x`). *>
fn RectAlign RectAlign.flipped_x(self) => { self.parent.flipped_x(), self.child.flipped_x() };
<* Flip the alignment on the x-axis. Same as `flipped_x` (Rust's deprecated `RectAlign::flip_x`). *>
fn RectAlign RectAlign.flip_x(self) => self.flipped_x();
<* Flip the alignment on the y-axis (Rust: `RectAlign::flipped_y`). *>
fn RectAlign RectAlign.flipped_y(self) => { self.parent.flipped_y(), self.child.flipped_y() };
<* Flip the alignment on the y-axis. Same as `flipped_y` (Rust's deprecated `RectAlign::flip_y`). *>
fn RectAlign RectAlign.flip_y(self) => self.flipped_y();
<* Flip the alignment on both axes (Rust: `RectAlign::flipped`). *>
fn RectAlign RectAlign.flipped(self) => { self.parent.flipped(), self.child.flipped() };
<* Flip the alignment on both axes. Same as `flipped` (Rust's deprecated `RectAlign::flip`). *>
fn RectAlign RectAlign.flip(self) => self.flipped();
<*
 Returns the 3 alternative `RectAlign`s that are flipped in various ways (`flipped_x`, `flipped_y`,
 `flipped`), for use with `rect_align::find_best_align` (Rust: `RectAlign::symmetries`).
*>
fn RectAlign[3] RectAlign.symmetries(self) => { self.flipped_x(), self.flipped_y(), self.flipped() };
<* Exact equality (Rust: `==`). *>
fn bool RectAlign.eq(self, RectAlign other) @operator(==)
	=> self.parent == other.parent && self.child == other.child;

<* Associated items of `RectAlign`: the named placements, `menu_aligns`, constructors and `find_best_align`. *>
module emath::rect_align;
import emath;

<* Along the top edge, leftmost (Rust: `RectAlign::TOP_START`). *>
const RectAlign TOP_START = { emath::LEFT_TOP, emath::LEFT_BOTTOM };
<* Along the top edge, centered (Rust: `RectAlign::TOP`). *>
const RectAlign TOP = { emath::CENTER_TOP, emath::CENTER_BOTTOM };
<* Along the top edge, rightmost (Rust: `RectAlign::TOP_END`). *>
const RectAlign TOP_END = { emath::RIGHT_TOP, emath::RIGHT_BOTTOM };
<* Along the right edge, topmost (Rust: `RectAlign::RIGHT_START`). *>
const RectAlign RIGHT_START = { emath::RIGHT_TOP, emath::LEFT_TOP };
<* Along the right edge, centered (Rust: `RectAlign::RIGHT`). *>
const RectAlign RIGHT = { emath::RIGHT_CENTER, emath::LEFT_CENTER };
<* Along the right edge, bottommost (Rust: `RectAlign::RIGHT_END`). *>
const RectAlign RIGHT_END = { emath::RIGHT_BOTTOM, emath::LEFT_BOTTOM };
<* Along the bottom edge, rightmost (Rust: `RectAlign::BOTTOM_END`). *>
const RectAlign BOTTOM_END = { emath::RIGHT_BOTTOM, emath::RIGHT_TOP };
<* Along the bottom edge, centered (Rust: `RectAlign::BOTTOM`). *>
const RectAlign BOTTOM = { emath::CENTER_BOTTOM, emath::CENTER_TOP };
<* Along the bottom edge, leftmost; the default (Rust: `RectAlign::BOTTOM_START`). *>
const RectAlign BOTTOM_START = { emath::LEFT_BOTTOM, emath::LEFT_TOP };
<* Along the left edge, bottommost (Rust: `RectAlign::LEFT_END`). *>
const RectAlign LEFT_END = { emath::LEFT_BOTTOM, emath::RIGHT_BOTTOM };
<* Along the left edge, centered (Rust: `RectAlign::LEFT`). *>
const RectAlign LEFT = { emath::LEFT_CENTER, emath::RIGHT_CENTER };
<* Along the left edge, topmost (Rust: `RectAlign::LEFT_START`). *>
const RectAlign LEFT_START = { emath::LEFT_TOP, emath::RIGHT_TOP };
<* The default placement (Rust: `Default for RectAlign`). *>
const RectAlign DEFAULT = BOTTOM_START;

<*
 The 12 most common menu positions as an array, for use with `rect_align::find_best_align`, in order
 of preference (Rust: `RectAlign::MENU_ALIGNS`).
*>
const RectAlign[12] MENU_ALIGNS = {
	BOTTOM_START, BOTTOM_END, TOP_START, TOP_END, RIGHT_END, RIGHT_START,
	LEFT_END, LEFT_START, TOP, RIGHT, BOTTOM, LEFT,
};

<* Convert an `Align2` to a `RectAlign`, positioning the child rect inside the parent (Rust: `RectAlign::from_align2`). *>
fn RectAlign from_align2(Align2 align) => { align, align };
<* The center of the child rect will be aligned to a corner of the parent rect (Rust: `RectAlign::over_corner`). *>
fn RectAlign over_corner(Align2 align) => { align, emath::CENTER_CENTER };
<* Position the child rect outside the parent rect (Rust: `RectAlign::outside`). *>
fn RectAlign outside(Align2 align) => { align, align.flipped() };

<*
 Look for the first alternative `RectAlign` that allows the child rect to fit
 inside the `content_rect` (Rust: `RectAlign::find_best_align`, which takes an iterator).

 If no alternative fits, the first is returned.
 If no alternatives are given, the `NO_CANDIDATES` fault is returned (Rust returns `None`).

 See also:
 - `RectAlign.symmetries` to calculate alternatives
 - `rect_align::MENU_ALIGNS` for the 12 common menu positions

 @return? emath::NO_CANDIDATES
*>
fn RectAlign? find_best_align(RectAlign[] values_to_try, Rect content_rect, Rect parent_rect, float gap, Vec2 expected_size)
{
	if (values_to_try.len == 0) return emath::NO_CANDIDATES~;
	foreach (align : values_to_try)
	{
		Rect suggested = align.align_rect(&parent_rect, expected_size, gap);
		if (content_rect.contains_rect(suggested)) return align;
	}
	return values_to_try[0];
}
