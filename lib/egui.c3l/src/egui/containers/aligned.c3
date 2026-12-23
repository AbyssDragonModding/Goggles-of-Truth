<*
 Aligned: place contents at a corner/edge/center of the available space (egui/src/containers/aligned.rs).

   aligned::new(emath::RIGHT_BOTTOM).show(ui, fn (Ui* ui, void* d) { ui.label("bottom right"); });

 The contents' size is measured on the first frame (shown invisibly) and remembered.
*>
module egui;
import emath, std::math @norecurse;

<*
 Align some widgets of unknown size within the available space of a `Ui`. Rust: `egui::Aligned`.

 For instance, this can put a group of widgets in the bottom-right corner of the parent `Ui`.

 egui is an immediate mode GUI, so the size of the contents is not known until they have been added.
 This container remembers the size from the previous pass, and uses that to place the contents.
 On the first pass (when no size is known yet) the contents are added invisibly, and a new pass is
 requested with `Context.request_discard`, so there is no visible flicker.

 Like a `Panel`, this reserves space in the parent `Ui` along its main axis, so you can e.g. put
 something at the bottom of a vertical `Ui` and keep adding widgets above it.

 More precisely: if the contents are aligned to the _end_ of the parent's main axis (e.g. `Align.MAX`
 in a top-down `Ui`), the cursor is moved so that widgets added afterwards end up _before_ the contents.
 Otherwise the cursor advances past the contents, as usual.
*>
struct Aligned
{
	Align2 align2;  // where to put the contents
	bool has_id_salt;  // is `id_salt_` set (else "aligned")
	String id_salt_;
}

<*
 A source for the unique `Id`, e.g. `.id_salt("second_aligned")`.
 Needed if you have several `Aligned` in the same `Ui`. Rust: `Aligned::id_salt`.
*>
fn Aligned Aligned.id_salt(self, String id_salt) { self.has_id_salt = true; self.id_salt_ = id_salt; return self; }

<*
 Where to put contents of the given size, aligned within `available_rect`.

 Never places the contents above or to the left of the available space,
 even if the contents are larger than the available space.
*>
fn Rect aligned_place(Align2 align2, Vec2 size, Rect available_rect) @private
{
	Pos2 left_top = math::max(align2.align_size_within_rect(size, available_rect).left_top(), available_rect.left_top());
	return rect::from_min_size(left_top, size);
}

<*
 Show the contents aligned. Widgets added after it fill the space before it (along the layout's main
 direction). `inner` of the result is `user`. Rust: `Aligned::show`.
*>
fn InnerResponse Aligned.show(&self, Ui* ui, UiFn add_contents, void* user = null)
{
	Id id = ui.make_persistent_id(self.has_id_salt ? self.id_salt_ : "aligned");
	Id size_id = id.with("size");
	Rect available_rect = ui.available_rect_before_wrap();
	Rect cursor_before = ui.cursor();
	Vec2* last_size = ui.ctx.memory().data.get(size_id, Vec2);
	Rect content_rect = last_size
		? rect::from_min_size(aligned_place(self.align2, *last_size, available_rect).left_top(), available_rect.size())
		: available_rect;

	Ui child = ui.new_child_at(content_rect, ui.placer.layout, "aligned");
	child.id = id;
	child.next_auto_id_salt = (ulong)id.with("auto");
	if (!last_size)
	{
		child.set_opacity(0.0f);  // the first (sizing) pass is invisible
		child.enabled = false;
	}
	add_contents(&child, user);
	ui.close_menu_requested |= child.close_menu_requested;
	Rect rect = child.min_rect();
	Response response = ui.allocate_rect(rect, SENSE_HOVER);
	Vec2 size = rect.size();
	if (!last_size || *last_size != size) ui.ctx.request_discard("Aligned: size changed");
	*ui.ctx.memory().data.get_or_default(size_id, Vec2) = size;

	Rect placed_rect = aligned_place(self.align2, size, available_rect);
	Direction main_dir = ui.placer.layout.main_dir;
	int axis = main_dir == TOP_DOWN || main_dir == BOTTOM_UP ? 1 : 0;
	float spacing = ui.style.spacing.item_spacing[axis];
	Align a = axis == 0 ? self.align2.x : self.align2.y;
	Rect cursor = cursor_before;
	if ((main_dir == LEFT_TO_RIGHT || main_dir == TOP_DOWN) && a == MAX)
	{
		cursor.max[axis] = placed_rect.min[axis] - spacing;
		ui.set_cursor(cursor);
	}
	else if ((main_dir == RIGHT_TO_LEFT || main_dir == BOTTOM_UP) && a == MIN)
	{
		cursor.min[axis] = placed_rect.max[axis] + spacing;
		ui.set_cursor(cursor);
	}
	return { user, response };
}

<* Constructors of `Aligned`. *>
module egui::aligned;
import egui, emath;

<*
 Align the contents within the available space of the parent `Ui`, like `align2` (e.g.
 `emath::RIGHT_BOTTOM`). Rust: `Aligned::new`.
*>
fn Aligned new(Align2 align2) => { .align2 = align2 };
