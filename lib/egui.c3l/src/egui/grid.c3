<*
 Grid: lay out widgets in rows and columns (egui/src/grid.rs).

   grid::new("settings").striped(true).show(ui, fn (Ui* ui, void* app) {
       ui.label("Name:"); ui.text_edit_singleline(&a.name); ui.end_row();
       ui.label("Age:");  ui.add(&&drag_value::new(&a.age)); ui.end_row();
   }, app);

 The column widths and row heights are remembered between frames (Rust: `grid::State`, here `GridState`, in
 fixed arrays of at most `GRID_MAX_COLS` columns and `GRID_MAX_ROWS` rows).
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* Maximum number of grid columns. *>
const usz GRID_MAX_COLS = 32;
<* Maximum number of grid rows. *>
const usz GRID_MAX_ROWS = 1024;

<* Column widths and row heights of a grid, remembered between frames. Rust: `egui::grid::State` (crate-private). *>
struct GridState
{
	<* The width of the contents of each column, excluding the cell margins. *>
	float[GRID_MAX_COLS] col_widths;
	<* The height of the contents of each row, excluding the cell margins. *>
	float[GRID_MAX_ROWS] row_heights;
	usz num_cols; // columns in use
	usz num_rows; // rows in use
}

<*
 Width of column `c`, if known.
 @return? NOT_FOUND
*>
fn float? GridState.col_width(&self, usz c)
{
	if (c >= self.num_cols) return NOT_FOUND~;
	return self.col_widths[c];
}
<*
 Height of row `r`, if known.
 @return? NOT_FOUND
*>
fn float? GridState.row_height(&self, usz r)
{
	if (r >= self.num_rows) return NOT_FOUND~;
	return self.row_heights[r];
}
<* Make column `c` at least this wide. *>
fn void GridState.set_min_col_width(&self, usz c, float w)
{
	if (c >= GRID_MAX_COLS) return;
	while (self.num_cols <= c) self.col_widths[self.num_cols++] = 0;
	self.col_widths[c] = math::max(self.col_widths[c], w);
}
<* Make row `r` at least this high. *>
fn void GridState.set_min_row_height(&self, usz r, float h)
{
	if (r >= GRID_MAX_ROWS) return;
	while (self.num_rows <= r) self.row_heights[self.num_rows++] = 0;
	self.row_heights[r] = math::max(self.row_heights[r], h);
}
<*
 The sum of the outer widths of all columns: their widths plus their cell margins. This includes the outer margins
 of the first and last column, which stick out of the grid when `edge_margin` is off.
*>
fn float GridState.outer_width(&self, float margin_x)
{
	float sum = 0;
	foreach (w : self.col_widths[:self.num_cols]) sum += w;
	return sum + (float)self.num_cols * margin_x;
}
<* Same sizes? *>
fn bool GridState.equals(&self, GridState* other)
{
	if (self.num_cols != other.num_cols || self.num_rows != other.num_rows) return false;
	foreach (i, w : self.col_widths[:self.num_cols]) if (w != other.col_widths[i]) return false;
	foreach (i, h : self.row_heights[:self.num_rows]) if (h != other.row_heights[i]) return false;
	return true;
}

<* Half of `spacing` on each side of a cell (rounded so the two halves add up to the spacing), so that neighboring cells are `spacing` apart. *>
fn Margin cell_margin_from_spacing(Vec2 spacing)
{
	spacing = math::round(spacing);
	Vec2 half = math::floor(0.5f * spacing);
	return { (ichar)half.x, (ichar)(spacing.x - half.x), (ichar)half.y, (ichar)(spacing.y - half.y) };
}

<*
 Picks the background color of a grid row, if any (Rust: `Fn(usize, &Style) -> Option<Color32>`).
*>
alias GridRowColorFn = fn Color32?(usz row, Style* style, void* user);

<* Every other row gets `visuals.grid_stripe_fill()`. *>
fn Color32? striped_row_color(usz row, Style* style, void* user) @private
{
	if (row % 2 == 1) return style.visuals.grid_stripe_fill();
	return NOT_FOUND~;
}

<* Places widgets in the cells of a grid. Rust: `egui::grid::GridLayout` (crate-private). *>
struct GridLayout
{
	Context* ctx;            // the context
	Style* style;            // the style of the grid Ui
	Id id;                   // the grid
	<* First frame (no previous known state). *>
	bool is_first_frame;
	<* State of the previous frame (if any). This can be used to predict future sizes of cells. *>
	GridState prev_state;
	<* State accumulated during the current frame. *>
	GridState curr_state;
	Rect initial_available;  // space available to the grid
	<*
	 Are we inside an enclosing sizing pass (e.g. Resize measuring the minimum content width)? If so we must not
	 remember the (narrow) sizes we measure during it.
	*>
	bool sizing_pass;
	bool has_num_columns;    // is `num_columns` set
	usz num_columns;         // number of columns, if known
	<* Space around the contents of each cell. *>
	Margin cell_margin;
	<* The minimum size of the contents of a cell, excluding the cell margin. *>
	Vec2 min_cell_size;
	<* The maximum size of the contents of a cell, excluding the cell margin. *>
	Vec2 max_cell_size;
	GridRowColorFn color_picker; // row backgrounds, or null
	void* color_picker_user; // passed to `color_picker`
	usz col;                 // current column
	usz row;                 // current row
}

<* Width of column `col` last frame, or the minimum cell width. *>
fn float GridLayout.prev_col_width(&self, usz col) => self.prev_state.col_width(col) ?? self.min_cell_size.x;
<* Height of row `row` last frame, or the minimum cell height. *>
fn float GridLayout.prev_row_height(&self, usz row) => self.prev_state.row_height(row) ?? self.min_cell_size.y;
<* Is text wrapped in the cells (a maximum column width is set)? Rust: `GridLayout::wrap_text`. *>
fn bool GridLayout.wrap_text(&self) => math::is_finite(self.max_cell_size.x);

<* The space available in the current cell. Rust: `GridLayout::available_rect`. *>
fn Rect GridLayout.available_rect(&self, Region* region)
{
	bool is_last_column = self.has_num_columns && self.col + 1 == self.num_columns;
	Margin margin = self.cell_margin;
	float width;
	if (is_last_column)
	{
		if (self.is_first_frame)
		{
			width = self.curr_state.col_width(self.col) ?? self.min_cell_size.x;
		}
		else
		{
			width = math::min(self.initial_available.max.x - region.cursor.min.x - margin.sum().x, self.max_cell_size.x);
		}
	}
	else if (math::is_finite(self.max_cell_size.x))
	{
		width = self.max_cell_size.x;
	}
	else
	{
		width = self.prev_state.col_width(self.col) ?? self.curr_state.col_width(self.col) ?? self.min_cell_size.x;
	}
	width = math::max(width, self.curr_state.col_width(self.col) ?? 0.0f);
	Rect available = region.max_rect.intersect(region.cursor);
	float height = region.max_rect.max.y - available.min.y - margin.sum().y;
	height = math::min(math::max(height, self.min_cell_size.y), self.max_cell_size.y);
	return rect::from_min_size(available.min + margin.left_top(), { width, height });
}

<* The cell of the next widget. Rust: `GridLayout::next_cell`. *>
fn Rect GridLayout.next_cell(&self, Rect cursor, Vec2 child_size)
{
	float width = self.sizing_pass ? 0.0f : self.prev_state.col_width(self.col) ?? 0.0f;
	float height = self.prev_row_height(self.row);
	Vec2 size = math::max(child_size, (Vec2){ width, height });
	return rect::from_min_size(cursor.min + self.cell_margin.left_top(), size).round_ui();
}

<* The whole cell around `content_rect`, including its margin. Rust: `GridLayout::cell_rect_around`. *>
fn Rect GridLayout.cell_rect_around(&self, Rect content_rect) => content_rect + self.cell_margin;

<* Place a widget within its cell (left-aligned, vertically centered). Rust: `GridLayout::align_size_within_rect`. *>
fn Rect GridLayout.align_size_within_rect(&self, Vec2 size, Rect frame) => emath::LEFT_CENTER.align_size_within_rect(size, frame).round_ui();
<* Same as `align_size_within_rect`. Rust: `GridLayout::justify_and_align`. *>
fn Rect GridLayout.justify_and_align(&self, Rect frame, Vec2 size) => self.align_size_within_rect(size, frame);

<* Move the cursor to the next column. Rust: `GridLayout::advance`. *>
fn void GridLayout.advance(&self, Rect* cursor, Rect frame_rect, Rect widget_rect)
{
	bool debug_w = self.style.debug.show_expand_width;
	bool debug_h = self.style.debug.show_expand_height;
	if (debug_w || debug_h)
	{
		Rect rect = widget_rect;
		bool too_wide = rect.width() > self.prev_col_width(self.col);
		bool too_high = rect.height() > self.prev_row_height(self.row);
		if ((debug_w && too_wide) || (debug_h && too_high))
		{
			Painter painter = self.ctx.debug_painter();
			painter.rect_stroke(rect, epaint::CORNER_RADIUS_ZERO, { 1.0f, color32::LIGHT_BLUE }, INSIDE);
			Stroke stroke = { 2.5f, color32::from_rgb(200, 0, 0) };
			if (debug_w && too_wide)
			{
				painter.line_segment(rect.left_top(), rect.left_bottom(), stroke);
				painter.line_segment(rect.left_center(), rect.right_center(), stroke);
				painter.line_segment(rect.right_top(), rect.right_bottom(), stroke);
			}
		}
	}
	self.curr_state.set_min_col_width(self.col, math::max(widget_rect.width(), self.min_cell_size.x));
	self.curr_state.set_min_row_height(self.row, math::max(widget_rect.height(), self.min_cell_size.y));
	cursor.min.x += self.prev_col_width(self.col) + self.cell_margin.sum().x;
	self.col++;
}

<* Paint the background of the current row, if the color picker gives it one. *>
fn void GridLayout.paint_row(&self, Rect* cursor, Painter* painter)
{
	if (!self.color_picker) return;
	Color32? row_color = self.color_picker(self.row, self.style, self.color_picker_user);
	if (catch row_color) return;
	float? height = self.prev_state.row_height(self.row);
	if (catch height) return;
	Vec2 margin = self.cell_margin.sum();
	Vec2 outer_size = { self.prev_state.outer_width(margin.x), height + margin.y };
	Rect content_rect = rect::from_min_size(cursor.min, outer_size) - self.cell_margin;
	Rect rect = content_rect.expand2({ 0.0f, 0.5f * margin.y });
	rect = rect.expand2({ 2.0f, 0.0f }); // just looks better with some spacing on the sides
	painter.rect_filled(rect, corner_radius::same(2), row_color);
}

<* Move the cursor to the next row. Rust: `GridLayout::end_row`. *>
fn void GridLayout.end_row(&self, Rect* cursor, Painter* painter)
{
	cursor.min.x = self.initial_available.min.x;
	cursor.min.y += self.cell_margin.sum().y;
	cursor.min.y += self.curr_state.row_height(self.row) ?? self.min_cell_size.y;
	self.col = 0;
	self.row++;
	self.paint_row(cursor, painter);
}

<* Remember the measured sizes; if they changed, lay out again. Rust: `GridLayout::save`. *>
fn void GridLayout.save(&self)
{
	if (!self.curr_state.equals(&self.prev_state) || self.is_first_frame)
	{
		*self.ctx.memory().data.get_or_default(self.id, GridState) = self.curr_state;
		self.ctx.request_repaint();
	}
}

<*
 A simple grid layout: lay out widgets in rows and columns; call `ui.end_row()` after each row. Rust: `egui::Grid`.

 The cells are always laid out left to right, top-down.
 The contents of each cell will be aligned to the left and center.

 If you want to add multiple widgets to a cell you need to group them with `Ui.horizontal`, `Ui.vertical` etc.
*>
struct Grid
{
	IdSalt id_salt;          // source of the persistent id
	bool has_num_columns;    // is `num_columns_` set
	usz num_columns_;        // number of columns (lets the last column use the remaining width)
	bool has_min_col_width;  // is `min_col_width_` set
	float min_col_width_;    // narrowest a column can be (default: `spacing.interact_size.x`)
	bool has_min_row_height; // is `min_row_height_` set
	float min_row_height_;   // lowest a row can be (default: `spacing.interact_size.y`)
	Vec2 max_cell_size;      // largest a cell can be
	bool has_cell_margin;    // is `cell_margin_` set
	Margin cell_margin_;     // space around each cell (default: from `spacing.item_spacing`)
	Vec2b edge_margin_;      // keep the cell margin at the outer edges
	usz start_row_;          // index of the first row (for the stripes)
	bool has_color_picker;   // is `color_picker` set
	GridRowColorFn color_picker; // row background colors (null with `has_color_picker`: none)
	void* color_picker_user; // passed to `color_picker`
}

<* Allow dynamic coloring of the rows of the grid: `color_picker(row, style, user)` picks the background color of each row. Rust: `Grid::with_row_color`. *>
fn Grid Grid.with_row_color(self, GridRowColorFn color_picker, void* user = null)
{
	self.has_color_picker = true;
	self.color_picker = color_picker;
	self.color_picker_user = user;
	return self;
}
<* Set the number of columns. This allows the last column to expand to take up the rest of the space of the parent Ui. Rust: `Grid::num_columns`. *>
fn Grid Grid.num_columns(self, usz num_columns) { self.has_num_columns = true; self.num_columns_ = num_columns; return self; }
<*
 If `true`, add a subtle background color to odd rows (`false`: no stripes, even if the style has them). This can
 make a table easier to read. By default the style's `visuals` decide. Rust: `Grid::striped`.
*>
fn Grid Grid.striped(self, bool striped)
{
	if (striped) return self.with_row_color(&striped_row_color);
	return self.with_row_color(null);
}
<* Set the minimum width of each column, excluding the cell margin. Default: `spacing.interact_size.x`. Rust: `Grid::min_col_width`. *>
fn Grid Grid.min_col_width(self, float w) { self.has_min_col_width = true; self.min_col_width_ = w; return self; }
<* Set the minimum height of each row, excluding the cell margin. Default: `spacing.interact_size.y`. Rust: `Grid::min_row_height`. *>
fn Grid Grid.min_row_height(self, float h) { self.has_min_row_height = true; self.min_row_height_ = h; return self; }
<* Set the soft maximum width (wrapping width) of each column, excluding the cell margin. Rust: `Grid::max_col_width`. *>
fn Grid Grid.max_col_width(self, float w) { self.max_cell_size.x = w; return self; }
<*
 Set the spacing between the contents of neighboring cells (horizontal and vertical). Rust: `Grid::spacing`.

 This sets the cell margin to half of `spacing` on each side, so whichever of `spacing` and `cell_margin` you call
 last wins. Default: `spacing.item_spacing`.
*>
fn Grid Grid.spacing(self, Vec2 spacing) => self.cell_margin(cell_margin_from_spacing(spacing));
<*
 Set the space around the contents of each cell. Rust: `Grid::cell_margin`.

 This replaces any earlier `Grid.spacing`, and vice versa: whichever of the two you call last wins.
 Default: half of `spacing.item_spacing` on each side.
*>
fn Grid Grid.cell_margin(self, Margin m) { self.has_cell_margin = true; self.cell_margin_ = m; return self; }
<*
 Should the grid make room for the cell margins on its outside edges (per axis)? Rust: `Grid::edge_margin`.

 If `false` on an axis, the outer margins of the edge cells stick out of the grid, so that the cell contents line up
 with the content around the grid.

 Default: `false` on both axes, so that the grid lines up with the content around it.
*>
fn Grid Grid.edge_margin(self, Vec2b edge_margin) { self.edge_margin_ = edge_margin; return self; }
<*
 Change which row number the grid starts on. This can be useful when you show only a part of a large grid inside of
 a ScrollArea (`show_rows`), so that the stripes match. Rust: `Grid::start_row`.
*>
fn Grid Grid.start_row(self, usz start_row) { self.start_row_ = start_row; return self; }

struct GridCall @private
{
	Grid* grid;
	Id id;
	GridState* prev_state;
	Vec2 min_cell_size;
	Margin cell_margin;
	GridRowColorFn color_picker;
	void* color_picker_user;
	UiFn add_contents;
	void* user;
}

<* Lay out the grid that `add_contents` fills. Rust: `Grid::show`. *>
fn InnerResponse Grid.show(&self, Ui* ui, UiFn add_contents, void* user = null)
{
	float min_col_width = self.has_min_col_width ? self.min_col_width_ : ui.style.spacing.interact_size.x;
	float min_row_height = self.has_min_row_height ? self.min_row_height_ : ui.style.spacing.interact_size.y;
	Margin cell_margin = self.has_cell_margin ? self.cell_margin_ : cell_margin_from_spacing(ui.style.spacing.item_spacing);
	GridRowColorFn color_picker = self.color_picker;
	if (!self.has_color_picker && ui.style.visuals.grid_striped()) color_picker = &striped_row_color;
	Id id = ui.id.with_salt(self.id_salt);
	GridState* prev_state = ui.ctx.memory().data.get(id, GridState);
	Rect max_rect = ui.cursor().intersect(ui.max_rect());
	if (ui.is_grid())
	{
		Rect cell = ui.available_rect_before_wrap();
		max_rect.min = cell.min;
		max_rect.max.x = cell.max.x;
	}
	Margin outside = cell_margin.gate_xy(!self.edge_margin_);
	max_rect = rect::from_min_size(max_rect.min - outside.left_top(), max_rect.size() + (Vec2){ outside.sum().x, 0.0f });
	UiBuilder ui_builder = ui_builder::new().max_rect(max_rect);
	if (!prev_state)
	{
		if (ui.is_visible()) ui.ctx.request_discard("new Grid");
		ui_builder = ui_builder.sizing_pass().invisible();
	}
	GridCall call = { self, id, prev_state, { min_col_width, min_row_height }, cell_margin, color_picker, self.color_picker_user, add_contents, user };
	InnerResponse r = ui.scope_dyn_shrunk(ui_builder, outside, fn (Ui* ui, void* data) {
		ui.horizontal(fn (Ui* ui, void* data) {
			GridCall* c = data;
			GridLayout grid = grid_layout::new(ui, c.id, c.prev_state);
			grid.has_num_columns = c.grid.has_num_columns;
			grid.num_columns = c.grid.num_columns_;
			grid.color_picker = c.color_picker;
			grid.color_picker_user = c.color_picker_user;
			grid.min_cell_size = c.min_cell_size;
			grid.max_cell_size = c.grid.max_cell_size;
			grid.cell_margin = c.cell_margin;
			grid.row = c.grid.start_row_;
			if (grid.color_picker)
			{
				Rect cursor = ui.cursor();
				grid.paint_row(&cursor, &ui.painter);
			}
			ui.set_grid(&grid);
			c.add_contents(ui, c.user);
			ui.save_grid();
			ui.placer.grid = null;
		}, data);
	}, &call);
	return { user, r.response };
}

<* Use `grid` to place the widgets of this Ui (until `placer.grid` is reset). Rust: `Ui::set_grid` (crate-private). *>
fn void Ui.set_grid(&self, GridLayout* grid) => self.placer.grid = grid;
<* Remember the measured sizes of the grid. Rust: `Ui::save_grid` (crate-private). *>
fn void Ui.save_grid(&self)
{
	if (self.placer.grid) self.placer.grid.save();
}

<* Constructors of `Grid` (Rust: `Grid::...`). *>
module egui::grid;
import egui, emath;

<* Create a new Grid with a locally unique identifier (a String, IdSalt or integer). Rust: `Grid::new(id_salt)`. *>
macro Grid new(id_salt) => { .id_salt = egui::to_id_salt(id_salt), .max_cell_size = emath::VEC2_INFINITY };

<* Constructors of `GridLayout` (crate-private in Rust). *>
module egui::grid_layout;
import egui, emath;

<* A grid layout for `ui`, with the sizes remembered last frame (`prev_state` may be null). Rust: `GridLayout::new`. *>
fn GridLayout new(Ui* ui, Id id, GridState* prev_state)
{
	Rect initial_available = ui.placer.max_rect().intersect(ui.cursor());
	ui.ctx.check_for_id_clash(id, initial_available, "Grid");
	GridLayout g = {
		.ctx = ui.ctx,
		.style = &ui.style,
		.id = id,
		.is_first_frame = prev_state == null,
		.initial_available = initial_available,
		.sizing_pass = ui.is_sizing_pass(),
		.cell_margin = egui::cell_margin_from_spacing(ui.style.spacing.item_spacing),
		.min_cell_size = ui.style.spacing.interact_size,
		.max_cell_size = emath::VEC2_INFINITY,
	};
	if (prev_state) g.prev_state = *prev_state;
	return g;
}
