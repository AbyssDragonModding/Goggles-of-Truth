<*
 Strips: fixed-size cells in one direction, for dynamic layouts (egui_extras/src/strip.rs).
 In contrast to normal egui behavior, strip cells do *not* grow with their children.

   egui_extras::strip_builder::new(ui)
       .size(size::remainder().at_least(100))   // top cell
       .size(size::exact(40))                   // bottom cell
       .vertical(fn (Strip* strip, void* app) {
           strip.cell(fn (Ui* ui, void* app) { ui.label("Fixed"); }, app);
           strip.strip(fn (StripBuilder b, void* app) {
               b.sizes(size::remainder(), 2).horizontal(fn (Strip* s, void* app) {
                   s.cell(fn (Ui* ui, void*) { ui.label("Top Left"); });
                   s.cell(fn (Ui* ui, void*) { ui.label("Top Right"); });
               }, app);
           }, app);
       }, app);
*>
module egui_extras;
import egui, emath, epaint, std::math @norecurse, std::io;

<* Builds the contents of a strip (Rust: the `FnOnce(Strip)` closure). *>
alias StripFn = fn void(Strip* strip, void* user);
<* Builds a nested strip (Rust: the `FnOnce(StripBuilder)` closure of `Strip::strip`). *>
alias StripBuilderFn = fn void(StripBuilder builder, void* user);

<*
 Builder for creating a new `Strip`. Rust: `egui_extras::StripBuilder`.

 This can be used to do dynamic layouts.

 In contrast to normal egui behavior, strip cells do *not* grow with its children!

 First use `size` and `sizes` to allocate space for the rows or columns that will follow.
 Then build the strip with `horizontal`/`vertical`, and add cells to it using `Strip.cell`.
 The number of cells MUST match the number of pre-allocated sizes.

 See the module doc for an example.
*>
struct StripBuilder
{
	Ui* ui;
	Sizing sizing;
	bool clip_;
	Layout cell_layout_;
	Sense sense_;
}

<* Should we clip the contents of each cell? Default: false. Rust: `StripBuilder::clip`. *>
fn StripBuilder StripBuilder.clip(self, bool clip) { self.clip_ = clip; return self; }
<* The layout of the individual cells. Rust: `StripBuilder::cell_layout`. *>
fn StripBuilder StripBuilder.cell_layout(self, Layout cell_layout) { self.cell_layout_ = cell_layout; return self; }
<* What strip cells sense for (default: hover). Rust: `StripBuilder::sense`. *>
fn StripBuilder StripBuilder.sense(self, Sense sense) { self.sense_ = sense; return self; }
<* Allocate space for one column/row. Rust: `StripBuilder::size`. *>
fn StripBuilder StripBuilder.size(self, Size size) { self.sizing.add(size); return self; }
<* Allocate space for several columns/rows at once. Rust: `StripBuilder::sizes`. *>
fn StripBuilder StripBuilder.sizes(self, Size size, sz count)
{
	for (sz i = 0; i < count; i++) self.sizing.add(size);
	return self;
}

<* Internal. *>
fn Response StripBuilder.build(&self, CellDirection direction, StripFn strip, void* user)
{
	Rect avail = self.ui.available_rect_before_wrap();
	Vec2 spacing = self.ui.style.spacing.item_spacing;
	float[] lengths = direction == HORIZONTAL
		? self.sizing.to_lengths(avail.width(), spacing.x, self.ui.ctx.frame_allocator())
		: self.sizing.to_lengths(avail.height(), spacing.y, self.ui.ctx.frame_allocator());
	StripLayout layout = strip_layout::new(self.ui, direction, self.cell_layout_, self.sense_);
	Strip s = { .layout = &layout, .direction = direction, .clip = self.clip_, .sizes = lengths };
	strip(&s, user);
	// Rust: `Drop for Strip`: the cells not added are empty.
	while (s.size_index < s.sizes.len) s.empty();
	return layout.allocate_rect();
}

<*
 Build a horizontal strip: cells are positioned from left to right.
 Takes the available horizontal width, so there can't be anything right of the strip or the
 container will grow slowly! Rust: `StripBuilder::horizontal`.

 @return "A `Response` for hover events."
*>
fn Response StripBuilder.horizontal(self, StripFn strip, void* user = null) => self.build(HORIZONTAL, strip, user);

<*
 Build a vertical strip: cells are positioned from top to bottom.
 Takes the full available vertical height, so there can't be anything below of the strip or the
 container will grow slowly! Rust: `StripBuilder::vertical`.

 @return "A `Response` for hover events."
*>
fn Response StripBuilder.vertical(self, StripFn strip, void* user = null) => self.build(VERTICAL, strip, user);

<*
 A strip of cells which go in one direction. Each cell has a fixed size.
 In contrast to normal egui behavior, strip cells do *not* grow with its children!
 Rust: `egui_extras::Strip`.
*>
struct Strip
{
	StripLayout* layout;
	CellDirection direction;
	bool clip;
	float[] sizes;    // length of each cell
	sz size_index;   // the next cell
}

<* Internal. *>
fn CellSize[2] Strip.next_cell_size(&self)
{
	float size = 8.0f;  // anything will look wrong, so pick something that is obviously wrong
	if (self.size_index < self.sizes.len)
	{
		size = self.sizes[self.size_index];
		self.size_index++;
	}
	else
	{
		io::eprintfn("egui_extras: Added more `Strip` cells than were pre-allocated (%d pre-allocated)", self.sizes.len);
	}
	return self.direction == HORIZONTAL
		? (CellSize[2]){ cell_size::absolute(size), cell_size::remainder() }
		: (CellSize[2]){ cell_size::remainder(), cell_size::absolute(size) };
}

<* Add cell contents. Rust: `Strip::cell`. *>
fn void Strip.cell(&self, UiFn add_contents, void* user = null)
{
	CellSize[2] wh = self.next_cell_size();
	StripLayoutFlags flags = { .clip = self.clip };
	self.layout.add(flags, wh[0], wh[1], (ulong)self.size_index, add_contents, user);
}

<* Add an empty cell. Rust: `Strip::empty`. *>
fn void Strip.empty(&self)
{
	CellSize[2] wh = self.next_cell_size();
	self.layout.empty(wh[0], wh[1]);
}

struct NestedStrip @private
{
	StripBuilderFn f;
	void* user;
	bool clip;
}

<* Add a strip as a cell. Rust: `Strip::strip`. *>
fn void Strip.strip(&self, StripBuilderFn strip_builder, void* user = null)
{
	NestedStrip n = { strip_builder, user, self.clip };
	self.cell(fn (Ui* ui, void* data) {
		NestedStrip* n = data;
		n.f(strip_builder::new(ui).clip(n.clip), n.user);
	}, &n);
}

<* Constructors of `StripBuilder` (Rust: `StripBuilder::...`). *>
module egui_extras::strip_builder;
import egui_extras, egui;

<* Create a new strip builder in the free space of `ui`. Rust: `StripBuilder::new`. *>
fn StripBuilder new(Ui* ui)
{
	StripBuilder b = { .ui = ui, .cell_layout_ = *ui.layout(), .sense_ = egui::SENSE_HOVER };
	b.sizing.sizes.init(ui.ctx.frame_allocator());
	return b;
}
